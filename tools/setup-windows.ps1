# SPDX-License-Identifier: GPL-2.0-only
# One-command experimental build bootstrap. Never changes the Windows shell.
[CmdletBinding()]
param([switch]$ProbeOnly,[string]$SourceRoot)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$root = 'D:\Projects'
$src = if ($SourceRoot) { $SourceRoot } else { Join-Path $root 'plasma-windows' }
$craftRoot = Join-Path $root 'CraftRoot'
$tools = Join-Path $root 'PlasmaTools'
$logs = Join-Path $root 'PlasmaLogs'
if (-not [Environment]::Is64BitOperatingSystem -or $env:PROCESSOR_ARCHITECTURE -ne 'AMD64') {
    throw 'Run from 64-bit Windows on x64.'
}
if (-not (Test-Path 'D:\')) { throw 'Drive D: is required.' }
$free = (Get-PSDrive -Name D).Free
if ($free -lt 40GB) { throw 'At least 40 GB free on D: is recommended as a minimum for this experimental build; free more space first.' }
New-Item -ItemType Directory -Force -Path $root,$tools,$logs | Out-Null
$log = Join-Path $logs ('setup-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.log')
Start-Transcript -Path $log | Out-Null
$stage = 'initialization'
function Publish-Step([int]$Done,[string]$Activity) {
    if ($env:PLASMA_PROGRESS_FILE) {
        Add-Content -LiteralPath $env:PLASMA_PROGRESS_FILE -Value "$Done|$Activity" -Encoding UTF8
    }
    Write-Host "[checkpoint $Done/28] $Activity"
}
function Run([string]$Exe, [string[]]$Arguments) {
    Write-Host ('> ' + $Exe + ' ' + ($Arguments -join ' ')) -ForegroundColor Cyan
    & $Exe @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$Exe failed: exit $LASTEXITCODE" }
}
# Hosted runners ship incompatible GNU tools. Craft's BashShell.execute
# resolves executable names against Windows PATH before invoking its own bash.
# On CI use only native Windows, Git and host Python; Craft supplies Unix tools.
function Set-CIPath {
    $python = Get-Command python.exe -CommandType Application -ErrorAction Stop | Select-Object -First 1
    $pythonDir = Split-Path -Parent $python.Source
    # Git for Windows exposes a native launcher in cmd; bin includes sh.exe.
    # Do not reuse the directory of the inherited git.exe.
    $gitDir = Join-Path $env:ProgramFiles 'Git\cmd'
    if (-not (Test-Path -LiteralPath (Join-Path $gitDir 'git.exe') -PathType Leaf)) {
        throw 'Git for Windows native cmd launcher not found on hosted runner.'
    }
    $paths = @(
        $pythonDir,(Join-Path $pythonDir 'Scripts'),
        $gitDir,
        "$env:SystemRoot\System32",$env:SystemRoot,
        "$env:SystemRoot\System32\Wbem",
        "$env:SystemRoot\System32\WindowsPowerShell\v1.0"
    )
    $env:Path = ($paths | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -Unique) -join ';'
    foreach ($name in @('make.exe','mingw32-make.exe','sh.exe','gcc.exe','g++.exe','bash.exe')) {
        $foreign = Get-Command $name -CommandType Application -ErrorAction SilentlyContinue
        if ($foreign -and $name -ne 'bash.exe') {
            throw "Unexpected host build tool on isolated CI PATH: $($foreign.Source)"
        }
    }
    Write-Host "CI Git: $((Get-Command git.exe -CommandType Application).Source)"
    Write-Host "CI PATH: $env:Path"
    & (Join-Path $gitDir 'git.exe') --version
    if ($LASTEXITCODE -ne 0) { throw 'Git cmd launcher failed.' }
    Write-Host 'CI PATH isolated from preinstalled MinGW/MSYS/GNU tools.'
}
function Refresh-Path {
    if ($env:GITHUB_ACTIONS -eq 'true') { Set-CIPath; return }
    $env:Path = "$tools\Git\cmd;$tools\Python;$tools\Python\Scripts;$env:Path;" +
        [Environment]::GetEnvironmentVariable('Path','Machine') + ';' +
        [Environment]::GetEnvironmentVariable('Path','User')
}
function Find-Tool([string]$Name,[string]$Preferred) {
    if (Test-Path -LiteralPath $Preferred -PathType Leaf) { return $Preferred }
    $cmd = Get-Command $Name -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd -and $cmd.Source -notlike '*\WindowsApps\python*.exe') { return $cmd.Source }
    return $null
}
function Find-Python {
    $ErrorActionPreference = 'Continue'
    $candidates = New-Object 'System.Collections.Generic.List[string]'
    $candidates.Add((Join-Path $tools 'Python312\tools\python.exe'))
    $candidates.Add((Join-Path $tools 'Python\python.exe'))
    foreach ($launcher in @(Get-Command py.exe -CommandType Application -ErrorAction SilentlyContinue)) {
        if ($launcher.Source -like '*\WindowsApps\*') { continue }
        foreach ($selector in @('-3.12','-3.11','-3.13','-3')) {
            $result = & $launcher.Source $selector -c 'import sys; print(sys.executable)' 2>$null
            if ($LASTEXITCODE -eq 0 -and $result) {
                $candidates.Add([string]($result | Select-Object -Last 1))
            }
        }
    }
    foreach ($hive in @('HKCU:\Software\Python','HKLM:\Software\Python','HKLM:\Software\WOW6432Node\Python')) {
        foreach ($company in @(Get-ChildItem -LiteralPath $hive -ErrorAction SilentlyContinue)) {
            foreach ($tag in @(Get-ChildItem -LiteralPath $company.PSPath -ErrorAction SilentlyContinue)) {
                $key = Get-Item -LiteralPath ($tag.PSPath + '\InstallPath') -ErrorAction SilentlyContinue
                if ($key) {
                    $exe = $key.GetValue('ExecutablePath')
                    $dir = $key.GetValue('')
                    if ($exe) { $candidates.Add([string]$exe) }
                    if ($dir) { $candidates.Add((Join-Path $dir 'python.exe')) }
                }
            }
        }
    }
    foreach ($cmd in @(Get-Command python.exe -All -CommandType Application -ErrorAction SilentlyContinue)) {
        $candidates.Add($cmd.Source)
    }
    foreach ($parent in @("$env:LOCALAPPDATA\Programs\Python", $env:ProgramFiles, 'C:\', 'D:\', $tools)) {
        foreach ($dir in @(Get-ChildItem -LiteralPath $parent -Directory -Filter 'Python*' -ErrorAction SilentlyContinue)) {
            $candidates.Add((Join-Path $dir.FullName 'python.exe'))
        }
    }
    foreach ($exe in @($candidates | Select-Object -Unique)) {
        if ($exe -like '*\WindowsApps\*' -or -not (Test-Path -LiteralPath $exe -PathType Leaf)) { continue }
        try {
            $result = & $exe -c 'import sys; assert sys.version_info >= (3,11) and sys.maxsize > 2**32; print(sys.executable)' 2>$null
            if ($LASTEXITCODE -eq 0 -and $result) {
                return [string]($result | Select-Object -Last 1)
            }
        } catch { Write-Verbose "Python candidate unavailable: $exe" }
    }
    return $null
}
function Get-BuildPython {
    $found = Find-Python
    if ($found) { return $found }
    # Official CPython NuGet distribution is designed for build/CI machines.
    # Avoid Winget's installed-product detection and do not change system Python.
    $destination = Join-Path $tools 'Python312'
    $exe = Join-Path $destination 'tools\python.exe'
    $id = [Guid]::NewGuid().ToString('N')
    $archive = Join-Path $tools ("python-3.12.10-$id.zip")
    $extract = Join-Path $tools ("python-stage-$id")
    $url = 'https://api.nuget.org/v3-flatcontainer/python/3.12.10/python.3.12.10.nupkg'
    Write-Host "No usable Python found. Downloading official isolated CPython 3.12.10 x64 to D:." -ForegroundColor Cyan
    Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $archive
    Expand-Archive -LiteralPath $archive -DestinationPath $extract
    $candidate = Join-Path $extract 'tools\python.exe'
    if (-not (Test-Path -LiteralPath $candidate -PathType Leaf)) { throw 'Official NuGet archive did not contain tools\python.exe.' }
    Run $candidate @('-E','-c','import sys; assert sys.version_info[:3] == (3,12,10) and sys.maxsize > 2**32; print(sys.version)') | Out-Host
    if (Test-Path -LiteralPath $destination) {
        $backup = "$destination.previous-$id"
        Move-Item -LiteralPath $destination -Destination $backup
        Write-Host "Preserved previous Python directory: $backup"
    }
    Move-Item -LiteralPath $extract -Destination $destination
    if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) { throw 'Isolated Python executable missing after extraction.' }
    Run $exe @('-E','-c','import sys; assert sys.version_info[:3] == (3,12,10) and sys.maxsize > 2**32') | Out-Host
    Remove-Item -LiteralPath $archive -Force
    return $exe
}
function Find-Git {
    $ErrorActionPreference = 'Continue'
    $candidates = @((Join-Path $tools 'Git\cmd\git.exe'),
        "$env:ProgramFiles\Git\cmd\git.exe",
        "$env:LOCALAPPDATA\Programs\Git\cmd\git.exe")
    foreach ($cmd in @(Get-Command git.exe -All -CommandType Application -ErrorAction SilentlyContinue)) {
        $candidates += $cmd.Source
    }
    foreach ($exe in $candidates) {
        if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) { continue }
        try {
            $null = & $exe --version 2>$null
            if ($LASTEXITCODE -eq 0) { return $exe }
        } catch { Write-Verbose "Git candidate unavailable: $exe" }
    }
    return $null
}
function Install-IfMissing([string]$Id,[string]$Location,[scriptblock]$Detect) {
    $found = & $Detect
    if ($found) { return $found }
    $winget = Get-Command winget.exe -CommandType Application -ErrorAction Stop
    $argsInstall = @('install','--id',$Id,'-e','--source','winget','--location',$Location,'--accept-package-agreements','--accept-source-agreements')
    # Send installer output to the host, not the function's return value.
    & $winget.Source @argsInstall | Out-Host
    $code = $LASTEXITCODE
    Refresh-Path
    $found = & $Detect
    if ($found -and ($code -eq 0 -or $code -eq -1978335189)) { return $found }
    if ($code -ne 0) { throw "Winget $Id returned $code; no usable installation confirmed. Check installed tools and rerun." }
    throw "$Id installed but no usable executable was found. Reopen the terminal and rerun."
}
function Seed-LegacyLzma {
    # Exact archive/hash from the pinned Craft bootstrap recipe.
    $dir = Join-Path $craftRoot 'download\archives\libs\liblzma'
    $archive = Join-Path $dir 'xz-5.2.3.tar.xz'
    $expected = '7876096b053ad598c31f6df35f7de5cd9ff2ba3162e5a5554e4fc198447e0347'
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    if ((Test-Path -LiteralPath $archive -PathType Leaf) -and ((Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash -eq $expected)) {
        Write-Host 'Reusing verified liblzma source archive.'
        return
    }
    $urls = @(
        'https://downloads.sourceforge.net/project/lzmautils/xz-5.2.3.tar.xz',
        'https://sourceforge.net/projects/lzmautils/files/xz-5.2.3.tar.xz/download',
        'https://tukaani.org/xz/xz-5.2.3.tar.xz'
    )
    foreach ($url in $urls) {
        $tmp = "$archive.download-$([Guid]::NewGuid().ToString('N'))"
        try {
            Write-Host "Fetching pinned liblzma archive from $url"
            & curl.exe -fL --retry 2 --connect-timeout 20 --max-time 180 $url -o $tmp
            if ($LASTEXITCODE -ne 0) { throw 'Download failed.' }
            if ((Get-FileHash -LiteralPath $tmp -Algorithm SHA256).Hash -ne $expected) { throw 'Unexpected archive SHA256.' }
            Move-Item -LiteralPath $tmp -Destination $archive -Force
            Write-Host 'liblzma source SHA256 verified.'
            return
        } catch {
            Write-Warning $_.Exception.Message
        } finally {
            if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force }
        }
    }
    throw 'No mirror returned the exact expected liblzma archive. Existing build files were preserved.'
}
function Prepare-CpythonExternals([string]$Git) {
    # CPython 3.14.6 still builds these three vendored projects. The
    # historical Craft recipe devendors other libraries but not these.
    $externalRoot = Join-Path $tools 'CPythonExternals-3.14.6'
    New-Item -ItemType Directory -Force -Path $externalRoot | Out-Null
    $dependencies = @(
        @{ Name='zlib-ng-2.2.4'; Commit='a502e047655c31db29601def76ad6539acacf43d'; File='zlib.h.in' },
        @{ Name='mpdecimal-4.0.0'; Commit='48316ec025c1ebe500854c332be0a12c640c7301'; File='libmpdec\mpdecimal64vc.h' },
        @{ Name='zstd-1.5.7'; Commit='eef946ae8cf1591c0e5cc5f43486210768647c2e'; File='lib\zstd.h' }
    )
    foreach ($dependency in $dependencies) {
        $dest = Join-Path $externalRoot $dependency.Name
        if (-not (Test-Path -LiteralPath $dest)) {
            $stageDir = "$dest.stage-$([Guid]::NewGuid().ToString('N'))"
            Run $Git @('clone','--depth','1','--branch',$dependency.Name,'https://github.com/python/cpython-source-deps.git',$stageDir)
            $head = & $Git -C $stageDir rev-parse HEAD
            if ($LASTEXITCODE -ne 0 -or $head -ne $dependency.Commit) { throw "Unexpected CPython dependency commit: $($dependency.Name)" }
            if (-not (Test-Path -LiteralPath (Join-Path $stageDir $dependency.File))) { throw "Incomplete CPython dependency: $($dependency.Name)" }
            Move-Item -LiteralPath $stageDir -Destination $dest
        }
        $head = & $Git -C $dest rev-parse HEAD
        if ($LASTEXITCODE -ne 0 -or $head -ne $dependency.Commit) { throw "Unexpected existing CPython dependency: $dest" }
        if (-not (Test-Path -LiteralPath (Join-Path $dest $dependency.File))) { throw "Incomplete existing CPython dependency: $dest" }
        $dirty = & $Git -C $dest status --porcelain --untracked-files=no
        if ($LASTEXITCODE -ne 0 -or $dirty) { throw "Modified CPython dependency: $dest" }
    }
    # python.props consumes EXTERNALS_DIR; keep files outside Craft's
    # unpack directory so they survive automatic retries/rebuilds.
    $env:EXTERNALS_DIR = $externalRoot
    Write-Host "Verified CPython external source cache: $externalRoot"
}
function Find-VS {
    $where = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    if (-not (Test-Path $where)) { return $null }
    $found = & $where -latest -products '*' -version '[17.0,18.0)' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
    if ($found) { return ($found | Select-Object -First 1) }
    return $null
}
try {
    Publish-Step 0 'Preparing source'
    $stage = 'download source'
    $env:TEMP = Join-Path $tools 'Temp'
    $env:TMP = $env:TEMP
    New-Item -ItemType Directory -Force -Path $env:TEMP | Out-Null
    $env:PIP_CACHE_DIR = Join-Path $tools 'pip-cache'
    $env:CRAFT_ROOT = $craftRoot
    # Download current repository master via HTTPS. Do not overwrite an existing checkout.
    if (-not (Test-Path (Join-Path $src 'upstream-versions.json'))) {
        if (Test-Path $src) { throw "Existing unrecognized directory: $src. Move it manually; no data was removed." }
        $archive = Join-Path $tools 'plasma-source.zip'
        $extract = Join-Path $tools ('source-' + [Guid]::NewGuid().ToString('N'))
        Invoke-WebRequest -UseBasicParsing -Uri 'https://github.com/ExtremestoneGG/plasma-windows/archive/refs/heads/master.zip' -OutFile $archive
        Expand-Archive -LiteralPath $archive -DestinationPath $extract
        $folder = Join-Path $extract 'plasma-windows-master'
        if (-not (Test-Path (Join-Path $folder 'upstream-versions.json'))) { throw 'Unexpected source archive.' }
        Move-Item -LiteralPath $folder -Destination $src
    } else { Write-Host "Reusing source at $src (not automatically overwritten). Ensure it contains the latest setup files." }
    if (-not $ProbeOnly -and -not (Test-Path (Join-Path $src 'tools\build-plasma.ps1'))) { throw 'Old source snapshot. Move D:\Projects\plasma-windows aside, then rerun this setup.' }
    Publish-Step 1 'Checking source manifest'
    $stage = 'source manifest check'
    $manifest = Get-Content (Join-Path $src 'upstream-versions.json') -Raw | ConvertFrom-Json
    $issues = @()
    foreach ($component in $manifest.components.PSObject.Properties) {
        $dir = Join-Path (Join-Path $src 'patches') $component.Name
        foreach ($patch in $component.Value.patches) {
            if (-not (Test-Path (Join-Path $dir $patch))) { $issues += "$($component.Name): missing $patch" }
        }
        foreach ($patch in @(Get-ChildItem $dir -Filter '*.patch' -File)) {
            if ($patch.Name -notin $component.Value.patches) { $issues += "$($component.Name): unlisted $($patch.Name)" }
        }
    }
    if ($issues.Count) {
        $issues | ForEach-Object { Write-Warning $_ }
        if (-not $ProbeOnly) {
            throw 'Source manifest discrepancies detected. Update the source snapshot before trying the full build.'
        }
    }
    Publish-Step 2 'Checking Git, Python and MSVC'
    $stage = 'install Windows toolchain'
    Write-Host 'Setup revision: required-script-preflight-v15'
    Refresh-Path
    $git = Install-IfMissing 'Git.Git' (Join-Path $tools 'Git') { Find-Git }
    $python = Get-BuildPython
    Write-Host "Using Git: $git"
    Write-Host "Using Python: $python"
    $pythonDir = Split-Path -Parent $python
    $env:Path = (Split-Path -Parent $git) + ';' + $pythonDir + ';' + (Join-Path $pythonDir 'Scripts') + ';' + $env:Path
    Run $python @('-c','import sys; print(sys.version)')
    $pipCheck = & $python -c 'import importlib.util; print(int(importlib.util.find_spec(''pip'') is not None))'
    if ($LASTEXITCODE -ne 0 -or $pipCheck -ne '1') {
        Run $python @('-m','ensurepip','--upgrade')
    }
    $certifiCheck = & $python -c 'import importlib.util; print(int(importlib.util.find_spec(''certifi'') is not None))'
    if ($LASTEXITCODE -ne 0 -or $certifiCheck -ne '1') {
        if ($python -eq (Join-Path $tools 'Python312\tools\python.exe')) {
            Run $python @('-m','pip','install','certifi')
        } else {
            Run $python @('-m','pip','install','--user','certifi')
        }
    }
    Run $python @('-c','import certifi; print(certifi.where())')
    $vs = Find-VS
    if (-not $vs) {
        $winget = Get-Command winget.exe -CommandType Application -ErrorAction Stop
        $argsVS = '--passive --wait --norestart --installPath D:\Projects\PlasmaTools\VS2022 --path cache=D:\Projects\PlasmaTools\VSCache --add Microsoft.VisualStudio.Workload.VCTools --add Microsoft.VisualStudio.Component.VC.Tools.x86.x64 --add Microsoft.VisualStudio.Component.Windows10SDK.19041 --add Microsoft.VisualStudio.Component.VC.CMake.Project'
        Run $winget.Source @('install','--id','Microsoft.VisualStudio.2022.BuildTools','-e','--source','winget','--override',$argsVS,'--accept-package-agreements','--accept-source-agreements')
        $vs = Find-VS
        if (-not $vs) { throw 'MSVC v143 not discoverable; check Visual Studio Installer and restart if requested.' }
    }
    Publish-Step 3 'Resuming KDE Craft bootstrap'
    $stage = 'install KDE Craft'
    if (-not $env:CRAFT_LOG_FILE) { $env:CRAFT_LOG_FILE = Join-Path $logs ('craft-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.log') }
    Write-Host "Detailed Craft log: $env:CRAFT_LOG_FILE"
    $craftEnv = Join-Path $craftRoot 'craft\craftenv.ps1'
    if (-not (Test-Path $craftEnv)) {
        Seed-LegacyLzma
        Prepare-CpythonExternals $git
        $partial = Join-Path $craftRoot 'craft-tmp\bin\craft.py'
        $installed = Join-Path $craftRoot 'craft\bin\craft.py'
        $settings = Join-Path $craftRoot 'etc\CraftSettings.ini'
        if ((Test-Path $partial) -and (Test-Path $settings)) {
            Write-Host 'Resuming existing Craft bootstrap; installed packages and archives are preserved.' -ForegroundColor Green
            # The upstream setup wizard refuses a nonempty root. Resume the same
            # package transaction using its existing Craft script and package DB.
            $runner = $partial
            if (Test-Path $installed) { $runner = $installed }
            Run $python @($runner,'craft')
            if (-not (Test-Path $craftEnv)) { throw 'Resumed Craft transaction did not install craftenv.ps1.' }
            # Optional bootstrap shelf (start-menu entry/log coloring/toast) is
            # not required for the build; leave it and craft-tmp intact for recovery.
        } else {
            $bootstrap = Join-Path $tools 'CraftBootstrap.py'
            Invoke-WebRequest -UseBasicParsing -Uri 'https://raw.githubusercontent.com/KDE/craft/b575e0de959a88ed68be065ee01bcb8e13725eab/setup/CraftBootstrap.py' -OutFile $bootstrap
            Run $python @($bootstrap,'--prefix',$craftRoot,'--branch','b575e0de959a88ed68be065ee01bcb8e13725eab','--use-defaults')
        }
    }
    if (-not (Test-Path $craftEnv)) { throw 'Craft bootstrap did not create craftenv.ps1.' }
    $craftScript = Join-Path $craftRoot 'craft\bin\craft.py'
    if (-not (Test-Path $craftScript)) { throw 'Craft CLI missing after bootstrap.' }
    Publish-Step 4 'Craft ready; preparing pinned recipes'
    $stage = 'build'
    if ($ProbeOnly) {
        Run $python @($craftScript,'libs/qt6/qtbase')
        $build = Join-Path $root 'PlasmaProbeBuild'
        $cmake = Get-Command cmake.exe -ErrorAction SilentlyContinue
        if (-not $cmake) {
            $cmakeExe = Join-Path $vs 'Common7\IDE\CommonExtensions\Microsoft\CMake\CMake\bin\cmake.exe'
        } else { $cmakeExe = $cmake.Source }
        Run $cmakeExe @('-S',$src,'-B',$build,'-G','Visual Studio 17 2022','-A','x64',"-DCMAKE_PREFIX_PATH=$craftRoot")
        Run $cmakeExe @('--build',$build,'--config','Release','--parallel','4')
        if (-not (Test-Path (Join-Path $build 'Release\shell.exe'))) { throw 'Probe executable missing.' }
        Write-Host "Qt test shell compiled: $build\Release\shell.exe (NOT full Plasma)." -ForegroundColor Green
    } else {
        Run 'powershell.exe' @('-NoProfile','-ExecutionPolicy','Bypass','-File',(Join-Path $src 'tools\build-plasma.ps1'),'-CraftRoot',$craftRoot,'-Python',$python)
    }
    Publish-Step 28 'Build complete'
} catch {
    Write-Host "STOPPED at $stage : $($_.Exception.Message)" -ForegroundColor Red
    Write-Host "Log: $log"
    exit 1
} finally { Stop-Transcript | Out-Null }
Write-Host "Log: $log"
