# SPDX-License-Identifier: GPL-2.0-only
# One-command experimental build bootstrap. Never changes the Windows shell.
[CmdletBinding()]
param([switch]$ProbeOnly)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$root = 'D:\Projects'
$src = Join-Path $root 'plasma-windows'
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
function Run([string]$Exe, [string[]]$Arguments) {
    Write-Host ('> ' + $Exe + ' ' + ($Arguments -join ' ')) -ForegroundColor Cyan
    & $Exe @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$Exe failed: exit $LASTEXITCODE" }
}
function Refresh-Path {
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
function Find-VS {
    $where = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    if (-not (Test-Path $where)) { return $null }
    $found = & $where -latest -products '*' -version '[17.0,18.0)' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
    if ($found) { return ($found | Select-Object -First 1) }
    return $null
}
try {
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
    $stage = 'install Windows toolchain'
    $winget = Get-Command winget.exe -ErrorAction Stop
    $env:Path = "$tools\Git\cmd;$tools\Python;$tools\Python\Scripts;$env:Path"
    $git = Find-Tool 'git.exe' (Join-Path $tools 'Git\cmd\git.exe')
    if (-not $git) {
        Run $winget.Source @('install','--id','Git.Git','-e','--source','winget','--location',(Join-Path $tools 'Git'),'--accept-package-agreements','--accept-source-agreements')
    }
    $python = Find-Tool 'python.exe' (Join-Path $tools 'Python\python.exe')
    if (-not $python) {
        Run $winget.Source @('install','--id','Python.Python.3.12','-e','--source','winget','--location',(Join-Path $tools 'Python'),'--accept-package-agreements','--accept-source-agreements')
    }
    Refresh-Path
    $git = Find-Tool 'git.exe' (Join-Path $tools 'Git\cmd\git.exe')
    $python = Find-Tool 'python.exe' (Join-Path $tools 'Python\python.exe')
    if (-not $git -or -not $python) { throw 'Git/Python not discoverable after install; reopen CMD and rerun.' }
    Run $python @('-c','import sys; assert sys.version_info >= (3,11), "Python >= 3.11 required"')
    Run $python @('-m','pip','install','--user','certifi')
    $vs = Find-VS
    if (-not $vs) {
        $argsVS = '--passive --wait --norestart --installPath D:\Projects\PlasmaTools\VS2022 --path cache=D:\Projects\PlasmaTools\VSCache --add Microsoft.VisualStudio.Workload.VCTools --add Microsoft.VisualStudio.Component.VC.Tools.x86.x64 --add Microsoft.VisualStudio.Component.Windows10SDK.19041 --add Microsoft.VisualStudio.Component.VC.CMake.Project'
        Run $winget.Source @('install','--id','Microsoft.VisualStudio.2022.BuildTools','-e','--source','winget','--override',$argsVS,'--accept-package-agreements','--accept-source-agreements')
        $vs = Find-VS
        if (-not $vs) { throw 'MSVC v143 not discoverable; check Visual Studio Installer and restart if requested.' }
    }
    $stage = 'install KDE Craft'
    $craftEnv = Join-Path $craftRoot 'craft\craftenv.ps1'
    if (-not (Test-Path $craftEnv)) {
        $bootstrap = Join-Path $tools 'CraftBootstrap.py'
        Invoke-WebRequest -UseBasicParsing -Uri 'https://raw.githubusercontent.com/KDE/craft/b575e0de959a88ed68be065ee01bcb8e13725eab/setup/CraftBootstrap.py' -OutFile $bootstrap
        Run $python @($bootstrap,'--prefix',$craftRoot,'--branch','b575e0de959a88ed68be065ee01bcb8e13725eab','--use-defaults')
    }
    if (-not (Test-Path $craftEnv)) { throw 'Craft bootstrap did not create craftenv.ps1.' }
    . $craftEnv
    $stage = 'build'
    if ($ProbeOnly) {
        Run 'craft' @('qtbase')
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
} catch {
    Write-Host "STOPPED at $stage : $($_.Exception.Message)" -ForegroundColor Red
    Write-Host "Log: $log"
    exit 1
} finally { Stop-Transcript | Out-Null }
Write-Host "Log: $log"
