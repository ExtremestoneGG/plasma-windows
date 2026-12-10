# SPDX-License-Identifier: GPL-2.0-only
# Run in the dedicated Craft MSVC x64 environment.
[CmdletBinding()]
param([Parameter(Mandatory=$true)][string]$CraftRoot,
      [Parameter(Mandatory=$true)][string]$Python)
$ErrorActionPreference='Stop'
$src = Split-Path $PSScriptRoot -Parent
$bp = Join-Path $CraftRoot 'etc\blueprints\locations\craft-blueprints-kde'
$pin = '61e2618c29fa27f5ce76f7b1d14907462ef6d272'
function Publish-Step([int]$Done,[string]$Activity) {
    if ($env:PLASMA_PROGRESS_FILE) {
        Add-Content -LiteralPath $env:PLASMA_PROGRESS_FILE -Value "$Done|$Activity" -Encoding UTF8
    }
    Write-Host "[checkpoint $Done/28] $Activity"
}
function Check-Native([string]$Name,[string[]]$ArgsList) {
    Write-Host "> $Name $($ArgsList -join ' ')"
    & $Name @ArgsList
    if ($LASTEXITCODE -ne 0) { throw "$Name failed ($LASTEXITCODE)" }
}
# Match the historical KDE blueprint API to its historical Craft core.
# Bootstrap installs master even if its initial runner was pinned. Do not shim
# individual compiler flags or downgrade the installed binaries.
function Pin-CraftCore {
    $core = Join-Path $CraftRoot 'craft'
    $corePin = 'b575e0de959a88ed68be065ee01bcb8e13725eab'
    if (-not (Test-Path -LiteralPath (Join-Path $core '.git'))) { throw "Craft core Git checkout missing: $core" }
    $head = & git -C $core rev-parse HEAD
    if ($LASTEXITCODE -ne 0) { throw 'Cannot inspect Craft core revision.' }
    if ($head -ne $corePin) {
        $dirty = & git -C $core status --porcelain --untracked-files=no
        if ($LASTEXITCODE -ne 0 -or $dirty) { throw 'Tracked Craft core changes detected; refusing to overwrite them.' }
        $backup = Join-Path $CraftRoot 'plasma-core-recovery'
        New-Item -ItemType Directory -Force -Path $backup | Out-Null
        $db = Join-Path $CraftRoot 'etc\blueprints\install.db'
        if (Test-Path -LiteralPath $db) {
            $dbBackup = Join-Path $backup ('install-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.db')
            Copy-Item -LiteralPath $db -Destination $dbBackup
        }
        $ref = 'refs/heads/plasma-recovery-' + $head.Substring(0,12)
        Check-Native 'git' @('-C',$core,'update-ref',$ref,$head)
        Check-Native 'git' @('-C',$core,'fetch','origin',$corePin)
        Check-Native 'git' @('-C',$core,'checkout','--detach',$corePin)
    }
    $head = & git -C $core rev-parse HEAD
    if ($LASTEXITCODE -ne 0 -or $head -ne $corePin) { throw 'Craft core pin verification failed.' }
    Write-Host "Craft core pinned: $head"
    # V8 removed the historical libzstd leaf to resolve its overlap with master.
    # The pinned core has no such recipe, so restore the exact historical copy.
    $oldZstd = Join-Path $bp 'libs\libzstd\libzstd.py'
    $coreZstd = Join-Path $core 'blueprints\libs\libzstd\libzstd.py'
    if (-not (Test-Path -LiteralPath $oldZstd) -and -not (Test-Path -LiteralPath $coreZstd)) {
        Check-Native 'git' @('-C',$bp,'restore',"--source=$pin",'--worktree','--','libs/libzstd')
        if (-not (Test-Path -LiteralPath $oldZstd)) { throw 'Historical libzstd recipe restore failed.' }
        Write-Host 'Restored historical libzstd recipe; previous backup retained.'
    }
}
# Craft core may have migrated recipes that also exist in the historical KDE
# checkout. Its loader merges directory trees and rejects duplicate leaves.
# Keep the core's own copy; move the old duplicate outside all blueprint roots.
function Resolve-BlueprintOverlap {
    $core = Join-Path $CraftRoot 'craft\blueprints'
    if (-not (Test-Path -LiteralPath $core -PathType Container)) { throw "Craft core blueprints missing: $core" }
    $archive = Join-Path $CraftRoot 'plasma-blueprint-overlap-backup'
    $overlaps = @()
    foreach ($file in @(Get-ChildItem -LiteralPath $core -Filter '*.py' -File -Recurse)) {
        if ($file.BaseName -ne $file.Directory.Name) { continue }
        $relative = $file.FullName.Substring($core.Length).TrimStart('\','/')
        if (($relative -split '[\\/]') | Where-Object { $_.StartsWith('.') -or $_ -eq '__pycache__' }) { continue }
        $other = Join-Path $bp $relative
        if (-not (Test-Path -LiteralPath $other -PathType Leaf)) { continue }
        # Never remove a fork-owned patched recipe, or a category containing other recipes.
        if ($relative -notmatch '^(libs|dev-utils|core)[\\/]') {
            throw "Unexpected overlapping KDE recipe: $relative. No recipe removed."
        }
        $oldDir = Split-Path -Parent $other
        $childRecipes = @(Get-ChildItem -LiteralPath $oldDir -Filter '*.py' -File -Recurse | Where-Object {
            $_.FullName -ne $other -and $_.BaseName -eq $_.Directory.Name
        })
        if ($childRecipes.Count) { throw "Overlapping category has nested recipes: $relative" }
        $overlaps += [pscustomobject]@{ Relative=$relative; Directory=$oldDir }
    }
    foreach ($item in $overlaps) {
        $relDir = Split-Path -Parent $item.Relative
        $backup = Join-Path $archive $relDir
        if (Test-Path -LiteralPath $backup) { $backup += '-' + [Guid]::NewGuid().ToString('N') }
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $backup) | Out-Null
        Move-Item -LiteralPath $item.Directory -Destination $backup
        Write-Host "Resolved duplicate $($item.Relative); using Craft core recipe. Backup: $backup"
    }
    Write-Host "Blueprint overlap preflight: $($overlaps.Count) duplicates resolved."
}
if (-not (Test-Path (Join-Path $bp '.git'))) { throw "Craft blueprint Git checkout not found: $bp" }
$marker = Join-Path $CraftRoot 'plasma-fork-blueprints.txt'
if (-not (Test-Path $marker)) {
    $dirty = & git -C $bp status --porcelain
    if ($LASTEXITCODE -ne 0 -or $dirty) { throw 'Existing blueprint changes detected; use a fresh dedicated CraftRoot.' }
    Check-Native 'git' @('-C',$bp,'fetch','origin',$pin)
    Check-Native 'git' @('-C',$bp,'checkout','--detach',$pin)
    Set-Content -LiteralPath $marker -Value $pin -Encoding ASCII
} elseif ((Get-Content $marker -Raw).Trim() -ne $pin) { throw 'Unexpected blueprint baseline marker.' }
$head = & git -C $bp rev-parse HEAD
if ($LASTEXITCODE -ne 0 -or $head -ne $pin) { throw 'Blueprint baseline changed; use a dedicated CraftRoot.' }
# Qt's historical Craft pattern requires a SUBST drive, not just junctions.
function Initialize-QtShortPath {
    $settingsPath = Join-Path $CraftRoot 'etc\CraftSettings.ini'
    if (-not (Test-Path -LiteralPath $settingsPath -PathType Leaf)) { throw "Missing Craft settings: $settingsPath" }
    $rootFull = [IO.Path]::GetFullPath($CraftRoot).TrimEnd('\')
    $occupied = @{}
    foreach ($drive in [IO.DriveInfo]::GetDrives()) { $occupied[$drive.Name.Substring(0,1).ToUpperInvariant()] = $true }
    foreach ($drive in @(Get-PSDrive -PSProvider FileSystem)) {
        if ($drive.Name -match '^[A-Za-z]
$settings = Join-Path $CraftRoot 'etc\CraftSettings.ini'
if (Test-Path $settings) {
    $content = Get-Content $settings -Raw
    if ($content -match '(?im)^\s*EnableDailyUpdates\s*=') {
        $content = [regex]::Replace($content,'(?im)^\s*EnableDailyUpdates\s*=.*$','EnableDailyUpdates = False')
        [IO.File]::WriteAllText($settings,$content,(New-Object Text.UTF8Encoding($false)))
    } else {
        # Craft may not persist its default value. Explicitly add under Blueprints.
        if ($content -match '(?im)^\[Blueprints\]\s*$') {
            $content = [regex]::Replace($content,'(?im)^\[Blueprints\]\s*$',"[Blueprints]" + [Environment]::NewLine + "EnableDailyUpdates = False")
            [IO.File]::WriteAllText($settings,$content,(New-Object Text.UTF8Encoding($false)))
        }
    }
}
Pin-CraftCore
Resolve-BlueprintOverlap
$qtShortDrive = Initialize-QtShortPath
Check-Native $Python @((Join-Path $src 'tools\configure-craft.py'),$bp)
# Craft chooses dependencies from the pinned blueprint tree. Disable binary cache
# for modified packages; do not claim success from an unpatched cached runtime.
$craftScript = Join-Path $CraftRoot 'craft\bin\craft.py'
if (-not (Test-Path $craftScript)) { throw 'Craft CLI missing.' }
$env:CRAFT_ROOT = $CraftRoot
$env:CMAKE_BUILD_PARALLEL_LEVEL = '4'
# The virtual/base recipe depends on the two repository updater packages.
# Pinning a checkout alone is insufficient: Craft will otherwise queue them
# as outdated and check out master again. Exclude only these two already
# provisioned source repositories, not virtual/base or any build dependency.
$craftArgs = @(
    $craftScript,
    '--no-cache',
    '--options','[BlueprintVersions]EnableDailyUpdates=False',
    '--options',"[ShortPath]DriveLetter=$qtShortDrive",
    '--options','craft/craft-core.ignored=True',
    '--options','craft/craft-blueprints-kde.ignored=True'
)
function Assert-RepositoryPins {
    $coreHead = & git -C (Join-Path $CraftRoot 'craft') rev-parse HEAD
    if ($LASTEXITCODE -ne 0 -or $coreHead -ne 'b575e0de959a88ed68be065ee01bcb8e13725eab') { throw 'Craft core changed during build; refusing to continue.' }
    $recipeHead = & git -C $bp rev-parse HEAD
    if ($LASTEXITCODE -ne 0 -or $recipeHead -ne $pin) { throw 'KDE recipes changed during build; refusing to continue.' }
}
function Invoke-PinnedCraft([string[]]$Targets) {
    Assert-RepositoryPins
    Check-Native $Python ($craftArgs + $Targets)
    Assert-RepositoryPins
}
Write-Host 'Repository self-updates disabled for all build/probe calls.'
# Fully qualified recipe paths avoid virtual aliases such as libs/qt/qtbase.
$packages = @(
    'libs/qt6/qtbase',
    'kde/frameworks/tier1/kconfig',
    'kde/frameworks/tier1/kcoreaddons',
    'kde/frameworks/tier1/kwindowsystem',
    'kde/frameworks/tier2/kauth',
    'kde/frameworks/tier3/kded',
    'kde/frameworks/tier3/kiconthemes',
    'kde/frameworks/tier3/kio',
    'kde/frameworks/tier3/krunner',
    'kde/plasma/plasma-activities',
    'kde/plasma/plasma-activities-stats',
    'kde/plasma/libplasma',
    'kde/plasma/plasma5support',
    'kde/plasma/kactivitymanagerd'
)
$desktopPackages = @('kde/plasma/plasma-workspace','kde/plasma/plasma-desktop')
$allTargets = $packages + $desktopPackages
foreach ($target in $allTargets) {
    $leaf = ($target -split '/')[-1]
    $recipe = Join-Path $bp ($target + '/' + $leaf + '.py')
    if (-not (Test-Path -LiteralPath $recipe -PathType Leaf)) {
        throw "Required recipe missing: $recipe"
    }
}
# Probe the dependency graph before starting the potentially expensive Qt build.
# Craft --probe lists planned builds without performing compilation.
Publish-Step 5 'Checking complete Qt/KDE dependency plan (no compilation)'
Invoke-PinnedCraft (@('--probe') + $allTargets)
Write-Host 'Dependency plan resolved; checking Meson/MSVC before Qt.'
# Meson is a normal dependency of pixman/glib/cairo; install or reuse it now
# so that the captured-output preflight runs before their configuration.
Invoke-PinnedCraft @('python-modules/meson')
$craftPython = Join-Path $CraftRoot 'bin\python.exe'
if (-not (Test-Path -LiteralPath $craftPython)) { throw 'Craft runtime Python missing.' }
$env:VSLANG = '1033'
$mesonRepair = Join-Path $PSScriptRoot 'repair-meson-capture.py'
Invoke-PinnedCraft @('--run',$craftPython,$mesonRepair,$CraftRoot,'--verify')
Write-Host 'Meson/MSVC preflight passed; resuming native compilation.'
$done = 5
foreach ($package in $packages) {
    Publish-Step $done "Building target: $package"
    Invoke-PinnedCraft @($package)
    $done++
}
# Compile the actual Plasma workspace and desktop, not the root Qt probe.
# Missing KWin/ScreenSaver interface metadata is a build error; never fake success.
Publish-Step 19 'Preparing D-Bus interface metadata'
& (Join-Path $PSScriptRoot 'install-dbus-interfaces.ps1') -CraftRoot $CraftRoot
$done = 20
foreach ($package in $desktopPackages) {
    Publish-Step $done "Building target: $package"
    Invoke-PinnedCraft @($package)
    $done++
}
Publish-Step 22 'Checking required Plasma executables'
foreach ($exe in @('plasmashell.exe','kded6.exe','kactivitymanagerd.exe','dbus-daemon.exe')) {
    if (-not (Test-Path (Join-Path $CraftRoot "bin\$exe"))) { throw "Required binary missing: $exe" }
}
# Native plugin compilation from the actual VS developer environment.
$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
$vs = & $vswhere -latest -products '*' -version '[17.0,18.0)' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if (-not $vs) { throw 'MSVC 2022 not found' }
$vcvars = Join-Path $vs 'VC\Auxiliary\Build\vcvars64.bat'
$done = 23
foreach ($file in @('build-startmenu.cmd','build-applets.cmd','build-trayhost.cmd')) {
    Publish-Step $done "Native component: $file"
    $cmd = Join-Path $PSScriptRoot $file
    Check-Native 'cmd.exe' @('/d','/s','/c',('""'+$vcvars+'" && call "'+$cmd+'""'))
    $done++
}
Publish-Step 26 'Packing runtime ZIP'
Check-Native 'cmd.exe' @('/d','/c',(Join-Path $PSScriptRoot 'make-vm-package.cmd'))
Publish-Step 27 'Verifying runtime archive'
$zip = Join-Path $src 'vm-package\plasma-vm.zip'
if (-not (Test-Path $zip)) { throw 'Runtime package missing' }
Write-Host "Experimental Plasma runtime package: $zip" -ForegroundColor Green
) { $occupied[$drive.Name.ToUpperInvariant()] = $true }
    }
    foreach ($drive in @(Get-ChildItem 'HKCU:\Network' -ErrorAction SilentlyContinue)) {
        if ($drive.PSChildName -match '^[A-Za-z]
$settings = Join-Path $CraftRoot 'etc\CraftSettings.ini'
if (Test-Path $settings) {
    $content = Get-Content $settings -Raw
    if ($content -match '(?im)^\s*EnableDailyUpdates\s*=') {
        $content = [regex]::Replace($content,'(?im)^\s*EnableDailyUpdates\s*=.*$','EnableDailyUpdates = False')
        [IO.File]::WriteAllText($settings,$content,(New-Object Text.UTF8Encoding($false)))
    } else {
        # Craft may not persist its default value. Explicitly add under Blueprints.
        if ($content -match '(?im)^\[Blueprints\]\s*$') {
            $content = [regex]::Replace($content,'(?im)^\[Blueprints\]\s*$',"[Blueprints]" + [Environment]::NewLine + "EnableDailyUpdates = False")
            [IO.File]::WriteAllText($settings,$content,(New-Object Text.UTF8Encoding($false)))
        }
    }
}
Pin-CraftCore
Resolve-BlueprintOverlap
Check-Native $Python @((Join-Path $src 'tools\configure-craft.py'),$bp)
# Craft chooses dependencies from the pinned blueprint tree. Disable binary cache
# for modified packages; do not claim success from an unpatched cached runtime.
$craftScript = Join-Path $CraftRoot 'craft\bin\craft.py'
if (-not (Test-Path $craftScript)) { throw 'Craft CLI missing.' }
$env:CRAFT_ROOT = $CraftRoot
$env:CMAKE_BUILD_PARALLEL_LEVEL = '4'
# The virtual/base recipe depends on the two repository updater packages.
# Pinning a checkout alone is insufficient: Craft will otherwise queue them
# as outdated and check out master again. Exclude only these two already
# provisioned source repositories, not virtual/base or any build dependency.
$craftArgs = @(
    $craftScript,
    '--no-cache',
    '--options','[BlueprintVersions]EnableDailyUpdates=False',
    '--options','craft/craft-core.ignored=True',
    '--options','craft/craft-blueprints-kde.ignored=True'
)
function Assert-RepositoryPins {
    $coreHead = & git -C (Join-Path $CraftRoot 'craft') rev-parse HEAD
    if ($LASTEXITCODE -ne 0 -or $coreHead -ne 'b575e0de959a88ed68be065ee01bcb8e13725eab') { throw 'Craft core changed during build; refusing to continue.' }
    $recipeHead = & git -C $bp rev-parse HEAD
    if ($LASTEXITCODE -ne 0 -or $recipeHead -ne $pin) { throw 'KDE recipes changed during build; refusing to continue.' }
}
function Invoke-PinnedCraft([string[]]$Targets) {
    Assert-RepositoryPins
    Check-Native $Python ($craftArgs + $Targets)
    Assert-RepositoryPins
}
Write-Host 'Repository self-updates disabled for all build/probe calls.'
# Fully qualified recipe paths avoid virtual aliases such as libs/qt/qtbase.
$packages = @(
    'libs/qt6/qtbase',
    'kde/frameworks/tier1/kconfig',
    'kde/frameworks/tier1/kcoreaddons',
    'kde/frameworks/tier1/kwindowsystem',
    'kde/frameworks/tier2/kauth',
    'kde/frameworks/tier3/kded',
    'kde/frameworks/tier3/kiconthemes',
    'kde/frameworks/tier3/kio',
    'kde/frameworks/tier3/krunner',
    'kde/plasma/plasma-activities',
    'kde/plasma/plasma-activities-stats',
    'kde/plasma/libplasma',
    'kde/plasma/plasma5support',
    'kde/plasma/kactivitymanagerd'
)
$desktopPackages = @('kde/plasma/plasma-workspace','kde/plasma/plasma-desktop')
$allTargets = $packages + $desktopPackages
foreach ($target in $allTargets) {
    $leaf = ($target -split '/')[-1]
    $recipe = Join-Path $bp ($target + '/' + $leaf + '.py')
    if (-not (Test-Path -LiteralPath $recipe -PathType Leaf)) {
        throw "Required recipe missing: $recipe"
    }
}
# Probe the dependency graph before starting the potentially expensive Qt build.
# Craft --probe lists planned builds without performing compilation.
Publish-Step 5 'Checking complete Qt/KDE dependency plan (no compilation)'
Invoke-PinnedCraft (@('--probe') + $allTargets)
Write-Host 'Dependency plan resolved; checking Meson/MSVC before Qt.'
# Meson is a normal dependency of pixman/glib/cairo; install or reuse it now
# so that the captured-output preflight runs before their configuration.
Invoke-PinnedCraft @('python-modules/meson')
$craftPython = Join-Path $CraftRoot 'bin\python.exe'
if (-not (Test-Path -LiteralPath $craftPython)) { throw 'Craft runtime Python missing.' }
$env:VSLANG = '1033'
$mesonRepair = Join-Path $PSScriptRoot 'repair-meson-capture.py'
Invoke-PinnedCraft @('--run',$craftPython,$mesonRepair,$CraftRoot,'--verify')
Write-Host 'Meson/MSVC preflight passed; resuming native compilation.'
$done = 5
foreach ($package in $packages) {
    Publish-Step $done "Building target: $package"
    Invoke-PinnedCraft @($package)
    $done++
}
# Compile the actual Plasma workspace and desktop, not the root Qt probe.
# Missing KWin/ScreenSaver interface metadata is a build error; never fake success.
Publish-Step 19 'Preparing D-Bus interface metadata'
& (Join-Path $PSScriptRoot 'install-dbus-interfaces.ps1') -CraftRoot $CraftRoot
$done = 20
foreach ($package in $desktopPackages) {
    Publish-Step $done "Building target: $package"
    Invoke-PinnedCraft @($package)
    $done++
}
Publish-Step 22 'Checking required Plasma executables'
foreach ($exe in @('plasmashell.exe','kded6.exe','kactivitymanagerd.exe','dbus-daemon.exe')) {
    if (-not (Test-Path (Join-Path $CraftRoot "bin\$exe"))) { throw "Required binary missing: $exe" }
}
# Native plugin compilation from the actual VS developer environment.
$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
$vs = & $vswhere -latest -products '*' -version '[17.0,18.0)' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if (-not $vs) { throw 'MSVC 2022 not found' }
$vcvars = Join-Path $vs 'VC\Auxiliary\Build\vcvars64.bat'
$done = 23
foreach ($file in @('build-startmenu.cmd','build-applets.cmd','build-trayhost.cmd')) {
    Publish-Step $done "Native component: $file"
    $cmd = Join-Path $PSScriptRoot $file
    Check-Native 'cmd.exe' @('/d','/s','/c',('""'+$vcvars+'" && call "'+$cmd+'""'))
    $done++
}
Publish-Step 26 'Packing runtime ZIP'
Check-Native 'cmd.exe' @('/d','/c',(Join-Path $PSScriptRoot 'make-vm-package.cmd'))
Publish-Step 27 'Verifying runtime archive'
$zip = Join-Path $src 'vm-package\plasma-vm.zip'
if (-not (Test-Path $zip)) { throw 'Runtime package missing' }
Write-Host "Experimental Plasma runtime package: $zip" -ForegroundColor Green
) { $occupied[$drive.PSChildName.ToUpperInvariant()] = $true }
    }
    $owned = @{}
    $substLines = & subst.exe
    if ($LASTEXITCODE -ne 0) { throw 'Could not enumerate SUBST drives.' }
    foreach ($line in $substLines) {
        if ($line -match '^\s*([A-Za-z]):\\:\s*=>\s*(.+?)\s*
$settings = Join-Path $CraftRoot 'etc\CraftSettings.ini'
if (Test-Path $settings) {
    $content = Get-Content $settings -Raw
    if ($content -match '(?im)^\s*EnableDailyUpdates\s*=') {
        $content = [regex]::Replace($content,'(?im)^\s*EnableDailyUpdates\s*=.*$','EnableDailyUpdates = False')
        [IO.File]::WriteAllText($settings,$content,(New-Object Text.UTF8Encoding($false)))
    } else {
        # Craft may not persist its default value. Explicitly add under Blueprints.
        if ($content -match '(?im)^\[Blueprints\]\s*$') {
            $content = [regex]::Replace($content,'(?im)^\[Blueprints\]\s*$',"[Blueprints]" + [Environment]::NewLine + "EnableDailyUpdates = False")
            [IO.File]::WriteAllText($settings,$content,(New-Object Text.UTF8Encoding($false)))
        }
    }
}
Pin-CraftCore
Resolve-BlueprintOverlap
Check-Native $Python @((Join-Path $src 'tools\configure-craft.py'),$bp)
# Craft chooses dependencies from the pinned blueprint tree. Disable binary cache
# for modified packages; do not claim success from an unpatched cached runtime.
$craftScript = Join-Path $CraftRoot 'craft\bin\craft.py'
if (-not (Test-Path $craftScript)) { throw 'Craft CLI missing.' }
$env:CRAFT_ROOT = $CraftRoot
$env:CMAKE_BUILD_PARALLEL_LEVEL = '4'
# The virtual/base recipe depends on the two repository updater packages.
# Pinning a checkout alone is insufficient: Craft will otherwise queue them
# as outdated and check out master again. Exclude only these two already
# provisioned source repositories, not virtual/base or any build dependency.
$craftArgs = @(
    $craftScript,
    '--no-cache',
    '--options','[BlueprintVersions]EnableDailyUpdates=False',
    '--options','craft/craft-core.ignored=True',
    '--options','craft/craft-blueprints-kde.ignored=True'
)
function Assert-RepositoryPins {
    $coreHead = & git -C (Join-Path $CraftRoot 'craft') rev-parse HEAD
    if ($LASTEXITCODE -ne 0 -or $coreHead -ne 'b575e0de959a88ed68be065ee01bcb8e13725eab') { throw 'Craft core changed during build; refusing to continue.' }
    $recipeHead = & git -C $bp rev-parse HEAD
    if ($LASTEXITCODE -ne 0 -or $recipeHead -ne $pin) { throw 'KDE recipes changed during build; refusing to continue.' }
}
function Invoke-PinnedCraft([string[]]$Targets) {
    Assert-RepositoryPins
    Check-Native $Python ($craftArgs + $Targets)
    Assert-RepositoryPins
}
Write-Host 'Repository self-updates disabled for all build/probe calls.'
# Fully qualified recipe paths avoid virtual aliases such as libs/qt/qtbase.
$packages = @(
    'libs/qt6/qtbase',
    'kde/frameworks/tier1/kconfig',
    'kde/frameworks/tier1/kcoreaddons',
    'kde/frameworks/tier1/kwindowsystem',
    'kde/frameworks/tier2/kauth',
    'kde/frameworks/tier3/kded',
    'kde/frameworks/tier3/kiconthemes',
    'kde/frameworks/tier3/kio',
    'kde/frameworks/tier3/krunner',
    'kde/plasma/plasma-activities',
    'kde/plasma/plasma-activities-stats',
    'kde/plasma/libplasma',
    'kde/plasma/plasma5support',
    'kde/plasma/kactivitymanagerd'
)
$desktopPackages = @('kde/plasma/plasma-workspace','kde/plasma/plasma-desktop')
$allTargets = $packages + $desktopPackages
foreach ($target in $allTargets) {
    $leaf = ($target -split '/')[-1]
    $recipe = Join-Path $bp ($target + '/' + $leaf + '.py')
    if (-not (Test-Path -LiteralPath $recipe -PathType Leaf)) {
        throw "Required recipe missing: $recipe"
    }
}
# Probe the dependency graph before starting the potentially expensive Qt build.
# Craft --probe lists planned builds without performing compilation.
Publish-Step 5 'Checking complete Qt/KDE dependency plan (no compilation)'
Invoke-PinnedCraft (@('--probe') + $allTargets)
Write-Host 'Dependency plan resolved; checking Meson/MSVC before Qt.'
# Meson is a normal dependency of pixman/glib/cairo; install or reuse it now
# so that the captured-output preflight runs before their configuration.
Invoke-PinnedCraft @('python-modules/meson')
$craftPython = Join-Path $CraftRoot 'bin\python.exe'
if (-not (Test-Path -LiteralPath $craftPython)) { throw 'Craft runtime Python missing.' }
$env:VSLANG = '1033'
$mesonRepair = Join-Path $PSScriptRoot 'repair-meson-capture.py'
Invoke-PinnedCraft @('--run',$craftPython,$mesonRepair,$CraftRoot,'--verify')
Write-Host 'Meson/MSVC preflight passed; resuming native compilation.'
$done = 5
foreach ($package in $packages) {
    Publish-Step $done "Building target: $package"
    Invoke-PinnedCraft @($package)
    $done++
}
# Compile the actual Plasma workspace and desktop, not the root Qt probe.
# Missing KWin/ScreenSaver interface metadata is a build error; never fake success.
Publish-Step 19 'Preparing D-Bus interface metadata'
& (Join-Path $PSScriptRoot 'install-dbus-interfaces.ps1') -CraftRoot $CraftRoot
$done = 20
foreach ($package in $desktopPackages) {
    Publish-Step $done "Building target: $package"
    Invoke-PinnedCraft @($package)
    $done++
}
Publish-Step 22 'Checking required Plasma executables'
foreach ($exe in @('plasmashell.exe','kded6.exe','kactivitymanagerd.exe','dbus-daemon.exe')) {
    if (-not (Test-Path (Join-Path $CraftRoot "bin\$exe"))) { throw "Required binary missing: $exe" }
}
# Native plugin compilation from the actual VS developer environment.
$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
$vs = & $vswhere -latest -products '*' -version '[17.0,18.0)' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if (-not $vs) { throw 'MSVC 2022 not found' }
$vcvars = Join-Path $vs 'VC\Auxiliary\Build\vcvars64.bat'
$done = 23
foreach ($file in @('build-startmenu.cmd','build-applets.cmd','build-trayhost.cmd')) {
    Publish-Step $done "Native component: $file"
    $cmd = Join-Path $PSScriptRoot $file
    Check-Native 'cmd.exe' @('/d','/s','/c',('""'+$vcvars+'" && call "'+$cmd+'""'))
    $done++
}
Publish-Step 26 'Packing runtime ZIP'
Check-Native 'cmd.exe' @('/d','/c',(Join-Path $PSScriptRoot 'make-vm-package.cmd'))
Publish-Step 27 'Verifying runtime archive'
$zip = Join-Path $src 'vm-package\plasma-vm.zip'
if (-not (Test-Path $zip)) { throw 'Runtime package missing' }
Write-Host "Experimental Plasma runtime package: $zip" -ForegroundColor Green
) {
            $letter = $Matches[1].ToUpperInvariant()
            $target = $Matches[2].TrimEnd('\')
            $occupied[$letter] = $true
            if ($target -match ('^' + [regex]::Escape($rootFull) + '\\build(?:\\|$)')) { $owned[$letter] = $true }
        }
    }
    $content = [IO.File]::ReadAllText($settingsPath)
    $section = [regex]::new('(?ims)^\[ShortPath\][ \t]*\r?\n.*?(?=^\[|\z)')
    $match = $section.Match($content)
    $configured = $null
    if ($match.Success -and $match.Value -match '(?im)^[ \t]*DriveLetter[ \t]*=[ \t]*([A-Za-z]):[/\\]?[ \t]*\r?
$settings = Join-Path $CraftRoot 'etc\CraftSettings.ini'
if (Test-Path $settings) {
    $content = Get-Content $settings -Raw
    if ($content -match '(?im)^\s*EnableDailyUpdates\s*=') {
        $content = [regex]::Replace($content,'(?im)^\s*EnableDailyUpdates\s*=.*$','EnableDailyUpdates = False')
        [IO.File]::WriteAllText($settings,$content,(New-Object Text.UTF8Encoding($false)))
    } else {
        # Craft may not persist its default value. Explicitly add under Blueprints.
        if ($content -match '(?im)^\[Blueprints\]\s*$') {
            $content = [regex]::Replace($content,'(?im)^\[Blueprints\]\s*$',"[Blueprints]" + [Environment]::NewLine + "EnableDailyUpdates = False")
            [IO.File]::WriteAllText($settings,$content,(New-Object Text.UTF8Encoding($false)))
        }
    }
}
Pin-CraftCore
Resolve-BlueprintOverlap
Check-Native $Python @((Join-Path $src 'tools\configure-craft.py'),$bp)
# Craft chooses dependencies from the pinned blueprint tree. Disable binary cache
# for modified packages; do not claim success from an unpatched cached runtime.
$craftScript = Join-Path $CraftRoot 'craft\bin\craft.py'
if (-not (Test-Path $craftScript)) { throw 'Craft CLI missing.' }
$env:CRAFT_ROOT = $CraftRoot
$env:CMAKE_BUILD_PARALLEL_LEVEL = '4'
# The virtual/base recipe depends on the two repository updater packages.
# Pinning a checkout alone is insufficient: Craft will otherwise queue them
# as outdated and check out master again. Exclude only these two already
# provisioned source repositories, not virtual/base or any build dependency.
$craftArgs = @(
    $craftScript,
    '--no-cache',
    '--options','[BlueprintVersions]EnableDailyUpdates=False',
    '--options','craft/craft-core.ignored=True',
    '--options','craft/craft-blueprints-kde.ignored=True'
)
function Assert-RepositoryPins {
    $coreHead = & git -C (Join-Path $CraftRoot 'craft') rev-parse HEAD
    if ($LASTEXITCODE -ne 0 -or $coreHead -ne 'b575e0de959a88ed68be065ee01bcb8e13725eab') { throw 'Craft core changed during build; refusing to continue.' }
    $recipeHead = & git -C $bp rev-parse HEAD
    if ($LASTEXITCODE -ne 0 -or $recipeHead -ne $pin) { throw 'KDE recipes changed during build; refusing to continue.' }
}
function Invoke-PinnedCraft([string[]]$Targets) {
    Assert-RepositoryPins
    Check-Native $Python ($craftArgs + $Targets)
    Assert-RepositoryPins
}
Write-Host 'Repository self-updates disabled for all build/probe calls.'
# Fully qualified recipe paths avoid virtual aliases such as libs/qt/qtbase.
$packages = @(
    'libs/qt6/qtbase',
    'kde/frameworks/tier1/kconfig',
    'kde/frameworks/tier1/kcoreaddons',
    'kde/frameworks/tier1/kwindowsystem',
    'kde/frameworks/tier2/kauth',
    'kde/frameworks/tier3/kded',
    'kde/frameworks/tier3/kiconthemes',
    'kde/frameworks/tier3/kio',
    'kde/frameworks/tier3/krunner',
    'kde/plasma/plasma-activities',
    'kde/plasma/plasma-activities-stats',
    'kde/plasma/libplasma',
    'kde/plasma/plasma5support',
    'kde/plasma/kactivitymanagerd'
)
$desktopPackages = @('kde/plasma/plasma-workspace','kde/plasma/plasma-desktop')
$allTargets = $packages + $desktopPackages
foreach ($target in $allTargets) {
    $leaf = ($target -split '/')[-1]
    $recipe = Join-Path $bp ($target + '/' + $leaf + '.py')
    if (-not (Test-Path -LiteralPath $recipe -PathType Leaf)) {
        throw "Required recipe missing: $recipe"
    }
}
# Probe the dependency graph before starting the potentially expensive Qt build.
# Craft --probe lists planned builds without performing compilation.
Publish-Step 5 'Checking complete Qt/KDE dependency plan (no compilation)'
Invoke-PinnedCraft (@('--probe') + $allTargets)
Write-Host 'Dependency plan resolved; checking Meson/MSVC before Qt.'
# Meson is a normal dependency of pixman/glib/cairo; install or reuse it now
# so that the captured-output preflight runs before their configuration.
Invoke-PinnedCraft @('python-modules/meson')
$craftPython = Join-Path $CraftRoot 'bin\python.exe'
if (-not (Test-Path -LiteralPath $craftPython)) { throw 'Craft runtime Python missing.' }
$env:VSLANG = '1033'
$mesonRepair = Join-Path $PSScriptRoot 'repair-meson-capture.py'
Invoke-PinnedCraft @('--run',$craftPython,$mesonRepair,$CraftRoot,'--verify')
Write-Host 'Meson/MSVC preflight passed; resuming native compilation.'
$done = 5
foreach ($package in $packages) {
    Publish-Step $done "Building target: $package"
    Invoke-PinnedCraft @($package)
    $done++
}
# Compile the actual Plasma workspace and desktop, not the root Qt probe.
# Missing KWin/ScreenSaver interface metadata is a build error; never fake success.
Publish-Step 19 'Preparing D-Bus interface metadata'
& (Join-Path $PSScriptRoot 'install-dbus-interfaces.ps1') -CraftRoot $CraftRoot
$done = 20
foreach ($package in $desktopPackages) {
    Publish-Step $done "Building target: $package"
    Invoke-PinnedCraft @($package)
    $done++
}
Publish-Step 22 'Checking required Plasma executables'
foreach ($exe in @('plasmashell.exe','kded6.exe','kactivitymanagerd.exe','dbus-daemon.exe')) {
    if (-not (Test-Path (Join-Path $CraftRoot "bin\$exe"))) { throw "Required binary missing: $exe" }
}
# Native plugin compilation from the actual VS developer environment.
$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
$vs = & $vswhere -latest -products '*' -version '[17.0,18.0)' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if (-not $vs) { throw 'MSVC 2022 not found' }
$vcvars = Join-Path $vs 'VC\Auxiliary\Build\vcvars64.bat'
$done = 23
foreach ($file in @('build-startmenu.cmd','build-applets.cmd','build-trayhost.cmd')) {
    Publish-Step $done "Native component: $file"
    $cmd = Join-Path $PSScriptRoot $file
    Check-Native 'cmd.exe' @('/d','/s','/c',('""'+$vcvars+'" && call "'+$cmd+'""'))
    $done++
}
Publish-Step 26 'Packing runtime ZIP'
Check-Native 'cmd.exe' @('/d','/c',(Join-Path $PSScriptRoot 'make-vm-package.cmd'))
Publish-Step 27 'Verifying runtime archive'
$zip = Join-Path $src 'vm-package\plasma-vm.zip'
if (-not (Test-Path $zip)) { throw 'Runtime package missing' }
Write-Host "Experimental Plasma runtime package: $zip" -ForegroundColor Green
) {
        $configured = $Matches[1].ToUpperInvariant()
    }
    $candidates = @()
    if ($configured -and $configured -notin @('A','B','C','D')) { $candidates += $configured }
    $candidates += @('Z','W','X','Y','V','U','T','S','R','Q','P','O','N','M','L','K','J','I','H','G','F','E')
    $chosen = $null
    foreach ($letter in ($candidates | Select-Object -Unique)) {
        if ($letter -eq $configured -and $owned.ContainsKey($letter)) {
            $chosen = $letter
            break
        }
        if ($occupied.ContainsKey($letter)) { continue }
        # Only remove the mapping created by this test.
        & subst.exe ($letter + ':') $rootFull | Out-Host
        if ($LASTEXITCODE -ne 0) { continue }
        $valid = $false
        try {
            $valid = Test-Path -LiteralPath ($letter + ':\etc\CraftSettings.ini') -PathType Leaf
        } finally {
            & subst.exe ($letter + ':') /D | Out-Host
            if ($LASTEXITCODE -ne 0) { throw "Could not release temporary test drive $letter." }
        }
        if ($valid) {
            $chosen = $letter
            break
        }
    }
    if (-not $chosen) { throw 'No available SUBST drive for Qt. Existing drives were preserved.' }
    $value = $chosen + ':/'
    $line = "DriveLetter = $value"
    $newline = [Environment]::NewLine
    $endChars = [char[]]@([char]13,[char]10)
    if ($match.Success) {
        $block = $match.Value
        $key = [regex]::new('(?im)^[ \t]*DriveLetter[ \t]*=.*
$settings = Join-Path $CraftRoot 'etc\CraftSettings.ini'
if (Test-Path $settings) {
    $content = Get-Content $settings -Raw
    if ($content -match '(?im)^\s*EnableDailyUpdates\s*=') {
        $content = [regex]::Replace($content,'(?im)^\s*EnableDailyUpdates\s*=.*$','EnableDailyUpdates = False')
        [IO.File]::WriteAllText($settings,$content,(New-Object Text.UTF8Encoding($false)))
    } else {
        # Craft may not persist its default value. Explicitly add under Blueprints.
        if ($content -match '(?im)^\[Blueprints\]\s*$') {
            $content = [regex]::Replace($content,'(?im)^\[Blueprints\]\s*$',"[Blueprints]" + [Environment]::NewLine + "EnableDailyUpdates = False")
            [IO.File]::WriteAllText($settings,$content,(New-Object Text.UTF8Encoding($false)))
        }
    }
}
Pin-CraftCore
Resolve-BlueprintOverlap
Check-Native $Python @((Join-Path $src 'tools\configure-craft.py'),$bp)
# Craft chooses dependencies from the pinned blueprint tree. Disable binary cache
# for modified packages; do not claim success from an unpatched cached runtime.
$craftScript = Join-Path $CraftRoot 'craft\bin\craft.py'
if (-not (Test-Path $craftScript)) { throw 'Craft CLI missing.' }
$env:CRAFT_ROOT = $CraftRoot
$env:CMAKE_BUILD_PARALLEL_LEVEL = '4'
# The virtual/base recipe depends on the two repository updater packages.
# Pinning a checkout alone is insufficient: Craft will otherwise queue them
# as outdated and check out master again. Exclude only these two already
# provisioned source repositories, not virtual/base or any build dependency.
$craftArgs = @(
    $craftScript,
    '--no-cache',
    '--options','[BlueprintVersions]EnableDailyUpdates=False',
    '--options','craft/craft-core.ignored=True',
    '--options','craft/craft-blueprints-kde.ignored=True'
)
function Assert-RepositoryPins {
    $coreHead = & git -C (Join-Path $CraftRoot 'craft') rev-parse HEAD
    if ($LASTEXITCODE -ne 0 -or $coreHead -ne 'b575e0de959a88ed68be065ee01bcb8e13725eab') { throw 'Craft core changed during build; refusing to continue.' }
    $recipeHead = & git -C $bp rev-parse HEAD
    if ($LASTEXITCODE -ne 0 -or $recipeHead -ne $pin) { throw 'KDE recipes changed during build; refusing to continue.' }
}
function Invoke-PinnedCraft([string[]]$Targets) {
    Assert-RepositoryPins
    Check-Native $Python ($craftArgs + $Targets)
    Assert-RepositoryPins
}
Write-Host 'Repository self-updates disabled for all build/probe calls.'
# Fully qualified recipe paths avoid virtual aliases such as libs/qt/qtbase.
$packages = @(
    'libs/qt6/qtbase',
    'kde/frameworks/tier1/kconfig',
    'kde/frameworks/tier1/kcoreaddons',
    'kde/frameworks/tier1/kwindowsystem',
    'kde/frameworks/tier2/kauth',
    'kde/frameworks/tier3/kded',
    'kde/frameworks/tier3/kiconthemes',
    'kde/frameworks/tier3/kio',
    'kde/frameworks/tier3/krunner',
    'kde/plasma/plasma-activities',
    'kde/plasma/plasma-activities-stats',
    'kde/plasma/libplasma',
    'kde/plasma/plasma5support',
    'kde/plasma/kactivitymanagerd'
)
$desktopPackages = @('kde/plasma/plasma-workspace','kde/plasma/plasma-desktop')
$allTargets = $packages + $desktopPackages
foreach ($target in $allTargets) {
    $leaf = ($target -split '/')[-1]
    $recipe = Join-Path $bp ($target + '/' + $leaf + '.py')
    if (-not (Test-Path -LiteralPath $recipe -PathType Leaf)) {
        throw "Required recipe missing: $recipe"
    }
}
# Probe the dependency graph before starting the potentially expensive Qt build.
# Craft --probe lists planned builds without performing compilation.
Publish-Step 5 'Checking complete Qt/KDE dependency plan (no compilation)'
Invoke-PinnedCraft (@('--probe') + $allTargets)
Write-Host 'Dependency plan resolved; checking Meson/MSVC before Qt.'
# Meson is a normal dependency of pixman/glib/cairo; install or reuse it now
# so that the captured-output preflight runs before their configuration.
Invoke-PinnedCraft @('python-modules/meson')
$craftPython = Join-Path $CraftRoot 'bin\python.exe'
if (-not (Test-Path -LiteralPath $craftPython)) { throw 'Craft runtime Python missing.' }
$env:VSLANG = '1033'
$mesonRepair = Join-Path $PSScriptRoot 'repair-meson-capture.py'
Invoke-PinnedCraft @('--run',$craftPython,$mesonRepair,$CraftRoot,'--verify')
Write-Host 'Meson/MSVC preflight passed; resuming native compilation.'
$done = 5
foreach ($package in $packages) {
    Publish-Step $done "Building target: $package"
    Invoke-PinnedCraft @($package)
    $done++
}
# Compile the actual Plasma workspace and desktop, not the root Qt probe.
# Missing KWin/ScreenSaver interface metadata is a build error; never fake success.
Publish-Step 19 'Preparing D-Bus interface metadata'
& (Join-Path $PSScriptRoot 'install-dbus-interfaces.ps1') -CraftRoot $CraftRoot
$done = 20
foreach ($package in $desktopPackages) {
    Publish-Step $done "Building target: $package"
    Invoke-PinnedCraft @($package)
    $done++
}
Publish-Step 22 'Checking required Plasma executables'
foreach ($exe in @('plasmashell.exe','kded6.exe','kactivitymanagerd.exe','dbus-daemon.exe')) {
    if (-not (Test-Path (Join-Path $CraftRoot "bin\$exe"))) { throw "Required binary missing: $exe" }
}
# Native plugin compilation from the actual VS developer environment.
$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
$vs = & $vswhere -latest -products '*' -version '[17.0,18.0)' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if (-not $vs) { throw 'MSVC 2022 not found' }
$vcvars = Join-Path $vs 'VC\Auxiliary\Build\vcvars64.bat'
$done = 23
foreach ($file in @('build-startmenu.cmd','build-applets.cmd','build-trayhost.cmd')) {
    Publish-Step $done "Native component: $file"
    $cmd = Join-Path $PSScriptRoot $file
    Check-Native 'cmd.exe' @('/d','/s','/c',('""'+$vcvars+'" && call "'+$cmd+'""'))
    $done++
}
Publish-Step 26 'Packing runtime ZIP'
Check-Native 'cmd.exe' @('/d','/c',(Join-Path $PSScriptRoot 'make-vm-package.cmd'))
Publish-Step 27 'Verifying runtime archive'
$zip = Join-Path $src 'vm-package\plasma-vm.zip'
if (-not (Test-Path $zip)) { throw 'Runtime package missing' }
Write-Host "Experimental Plasma runtime package: $zip" -ForegroundColor Green
)
        if ($key.IsMatch($block)) {
            $block = $key.Replace($block,$line,1)
        } else {
            $block = $block.TrimEnd($endChars) + $newline + $line + $newline + $newline
        }
        $updated = $content.Substring(0,$match.Index) + $block + $content.Substring($match.Index+$match.Length)
    } else {
        $updated = $content.TrimEnd($endChars) + $newline + $newline + "[ShortPath]" + $newline + $line + $newline
    }
    if ($updated -ne $content) {
        $backupDir = Join-Path $CraftRoot 'plasma-core-recovery'
        New-Item -ItemType Directory -Force -Path $backupDir | Out-Null
        $backup = Join-Path $backupDir ('CraftSettings-before-shortpath-' + [Guid]::NewGuid().ToString('N') + '.ini')
        Copy-Item -LiteralPath $settingsPath -Destination $backup
        [IO.File]::WriteAllText($settingsPath,$updated,(New-Object Text.UTF8Encoding($false)))
    }
    Write-Host "Qt short-path drive configured: $value (temporary alias; files remain on D:)"
    return $value
}
# Disable automatic recipe updates in this dedicated root, preserving the remaining settings.
$settings = Join-Path $CraftRoot 'etc\CraftSettings.ini'
if (Test-Path $settings) {
    $content = Get-Content $settings -Raw
    if ($content -match '(?im)^\s*EnableDailyUpdates\s*=') {
        $content = [regex]::Replace($content,'(?im)^\s*EnableDailyUpdates\s*=.*$','EnableDailyUpdates = False')
        [IO.File]::WriteAllText($settings,$content,(New-Object Text.UTF8Encoding($false)))
    } else {
        # Craft may not persist its default value. Explicitly add under Blueprints.
        if ($content -match '(?im)^\[Blueprints\]\s*$') {
            $content = [regex]::Replace($content,'(?im)^\[Blueprints\]\s*$',"[Blueprints]" + [Environment]::NewLine + "EnableDailyUpdates = False")
            [IO.File]::WriteAllText($settings,$content,(New-Object Text.UTF8Encoding($false)))
        }
    }
}
Pin-CraftCore
Resolve-BlueprintOverlap
Check-Native $Python @((Join-Path $src 'tools\configure-craft.py'),$bp)
# Craft chooses dependencies from the pinned blueprint tree. Disable binary cache
# for modified packages; do not claim success from an unpatched cached runtime.
$craftScript = Join-Path $CraftRoot 'craft\bin\craft.py'
if (-not (Test-Path $craftScript)) { throw 'Craft CLI missing.' }
$env:CRAFT_ROOT = $CraftRoot
$env:CMAKE_BUILD_PARALLEL_LEVEL = '4'
# The virtual/base recipe depends on the two repository updater packages.
# Pinning a checkout alone is insufficient: Craft will otherwise queue them
# as outdated and check out master again. Exclude only these two already
# provisioned source repositories, not virtual/base or any build dependency.
$craftArgs = @(
    $craftScript,
    '--no-cache',
    '--options','[BlueprintVersions]EnableDailyUpdates=False',
    '--options','craft/craft-core.ignored=True',
    '--options','craft/craft-blueprints-kde.ignored=True'
)
function Assert-RepositoryPins {
    $coreHead = & git -C (Join-Path $CraftRoot 'craft') rev-parse HEAD
    if ($LASTEXITCODE -ne 0 -or $coreHead -ne 'b575e0de959a88ed68be065ee01bcb8e13725eab') { throw 'Craft core changed during build; refusing to continue.' }
    $recipeHead = & git -C $bp rev-parse HEAD
    if ($LASTEXITCODE -ne 0 -or $recipeHead -ne $pin) { throw 'KDE recipes changed during build; refusing to continue.' }
}
function Invoke-PinnedCraft([string[]]$Targets) {
    Assert-RepositoryPins
    Check-Native $Python ($craftArgs + $Targets)
    Assert-RepositoryPins
}
Write-Host 'Repository self-updates disabled for all build/probe calls.'
# Fully qualified recipe paths avoid virtual aliases such as libs/qt/qtbase.
$packages = @(
    'libs/qt6/qtbase',
    'kde/frameworks/tier1/kconfig',
    'kde/frameworks/tier1/kcoreaddons',
    'kde/frameworks/tier1/kwindowsystem',
    'kde/frameworks/tier2/kauth',
    'kde/frameworks/tier3/kded',
    'kde/frameworks/tier3/kiconthemes',
    'kde/frameworks/tier3/kio',
    'kde/frameworks/tier3/krunner',
    'kde/plasma/plasma-activities',
    'kde/plasma/plasma-activities-stats',
    'kde/plasma/libplasma',
    'kde/plasma/plasma5support',
    'kde/plasma/kactivitymanagerd'
)
$desktopPackages = @('kde/plasma/plasma-workspace','kde/plasma/plasma-desktop')
$allTargets = $packages + $desktopPackages
foreach ($target in $allTargets) {
    $leaf = ($target -split '/')[-1]
    $recipe = Join-Path $bp ($target + '/' + $leaf + '.py')
    if (-not (Test-Path -LiteralPath $recipe -PathType Leaf)) {
        throw "Required recipe missing: $recipe"
    }
}
# Probe the dependency graph before starting the potentially expensive Qt build.
# Craft --probe lists planned builds without performing compilation.
Publish-Step 5 'Checking complete Qt/KDE dependency plan (no compilation)'
Invoke-PinnedCraft (@('--probe') + $allTargets)
Write-Host 'Dependency plan resolved; checking Meson/MSVC before Qt.'
# Meson is a normal dependency of pixman/glib/cairo; install or reuse it now
# so that the captured-output preflight runs before their configuration.
Invoke-PinnedCraft @('python-modules/meson')
$craftPython = Join-Path $CraftRoot 'bin\python.exe'
if (-not (Test-Path -LiteralPath $craftPython)) { throw 'Craft runtime Python missing.' }
$env:VSLANG = '1033'
$mesonRepair = Join-Path $PSScriptRoot 'repair-meson-capture.py'
Invoke-PinnedCraft @('--run',$craftPython,$mesonRepair,$CraftRoot,'--verify')
Write-Host 'Meson/MSVC preflight passed; resuming native compilation.'
$done = 5
foreach ($package in $packages) {
    Publish-Step $done "Building target: $package"
    Invoke-PinnedCraft @($package)
    $done++
}
# Compile the actual Plasma workspace and desktop, not the root Qt probe.
# Missing KWin/ScreenSaver interface metadata is a build error; never fake success.
Publish-Step 19 'Preparing D-Bus interface metadata'
& (Join-Path $PSScriptRoot 'install-dbus-interfaces.ps1') -CraftRoot $CraftRoot
$done = 20
foreach ($package in $desktopPackages) {
    Publish-Step $done "Building target: $package"
    Invoke-PinnedCraft @($package)
    $done++
}
Publish-Step 22 'Checking required Plasma executables'
foreach ($exe in @('plasmashell.exe','kded6.exe','kactivitymanagerd.exe','dbus-daemon.exe')) {
    if (-not (Test-Path (Join-Path $CraftRoot "bin\$exe"))) { throw "Required binary missing: $exe" }
}
# Native plugin compilation from the actual VS developer environment.
$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
$vs = & $vswhere -latest -products '*' -version '[17.0,18.0)' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if (-not $vs) { throw 'MSVC 2022 not found' }
$vcvars = Join-Path $vs 'VC\Auxiliary\Build\vcvars64.bat'
$done = 23
foreach ($file in @('build-startmenu.cmd','build-applets.cmd','build-trayhost.cmd')) {
    Publish-Step $done "Native component: $file"
    $cmd = Join-Path $PSScriptRoot $file
    Check-Native 'cmd.exe' @('/d','/s','/c',('""'+$vcvars+'" && call "'+$cmd+'""'))
    $done++
}
Publish-Step 26 'Packing runtime ZIP'
Check-Native 'cmd.exe' @('/d','/c',(Join-Path $PSScriptRoot 'make-vm-package.cmd'))
Publish-Step 27 'Verifying runtime archive'
$zip = Join-Path $src 'vm-package\plasma-vm.zip'
if (-not (Test-Path $zip)) { throw 'Runtime package missing' }
Write-Host "Experimental Plasma runtime package: $zip" -ForegroundColor Green
