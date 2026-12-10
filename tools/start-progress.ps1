# SPDX-License-Identifier: GPL-2.0-only
[CmdletBinding()]
param([Parameter(Mandatory=$true)][ValidatePattern('^[a-f0-9]{40}$')][string]$Revision)
$ErrorActionPreference = 'Stop'
$root = 'D:\Projects'
$logs = Join-Path $root 'PlasmaLogs'
$tools = Join-Path $root 'PlasmaTools'
New-Item -ItemType Directory -Force -Path $logs,$tools | Out-Null
# Never launch a second compiler transaction against the same Craft root.
$active = @(Get-CimInstance Win32_Process -ErrorAction Stop | Where-Object {
    $_.ProcessId -ne $PID -and $_.CommandLine -and
    ($_.Name -match '^(python(w)?|powershell|pwsh)\.exe$') -and
    ($_.CommandLine -match '(?i)D:\\Projects\\CraftRoot\\(?:craft|craft-tmp)\\bin\\craft\.py|[\\/]plasma-setup-v[0-9]+\.ps1|[\\/]tools[\\/](?:setup-windows|build-plasma)\.ps1')
})
if ($active.Count) { throw "Another Plasma setup/Craft process is active (PID $($active.ProcessId -join ', ')). Do not run two builds simultaneously." }
$lockPath = Join-Path $logs 'progress-build.lock'
$lock = [IO.File]::Open($lockPath,[IO.FileMode]::OpenOrCreate,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
$timer = [Diagnostics.Stopwatch]::StartNew()
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$events = Join-Path $logs "progress-$stamp.txt"
$stdout = Join-Path $logs "console-$stamp.log"
$stderr = Join-Path $logs "errors-$stamp.log"
$craftLog = Join-Path $logs "craft-$stamp.log"
$env:PLASMA_PROGRESS_FILE = $events
$env:CRAFT_LOG_FILE = $craftLog
$env:PYTHONUNBUFFERED = '1'
$proc = $null
try {
    Write-Host 'PLASMA FOR WINDOWS - resumable native build' -ForegroundColor Cyan
    Write-Host 'Progress is checkpoint-based, not elapsed-time based. 100% requires successful package verification.'
    Write-Host "Logs: $logs"
    # Use a new immutable source snapshot, never overwrite the user's previous checkout.
    $sources = Join-Path $root 'PlasmaSources'
    New-Item -ItemType Directory -Force -Path $sources | Out-Null
    $src = Join-Path $sources $Revision
    if (-not (Test-Path (Join-Path $src 'tools\setup-windows.ps1'))) {
        $zip = Join-Path $tools "source-$Revision.zip"
        $stage = Join-Path $sources ("extract-" + [Guid]::NewGuid().ToString('N'))
        Write-Progress -Id 1 -Activity 'Plasma build - 0%' -Status 'Downloading exact source revision' -PercentComplete 0
        & curl.exe -fL --retry 2 "https://github.com/ExtremestoneGG/plasma-windows/archive/$Revision.zip" -o $zip
        if ($LASTEXITCODE -ne 0) { throw 'Source download failed.' }
        Expand-Archive -LiteralPath $zip -DestinationPath $stage
        $folder = Join-Path $stage "plasma-windows-$Revision"
        if (-not (Test-Path (Join-Path $folder 'tools\setup-windows.ps1'))) { throw 'Unexpected source archive.' }
        Move-Item -LiteralPath $folder -Destination $src
    }
    # Parse every PowerShell entry point actually used by the resumable build.
    # Legacy maintenance scripts are not part of this execution path.
    $requiredScripts = @('start-progress.ps1','setup-windows.ps1','build-plasma.ps1','install-dbus-interfaces.ps1')
    foreach ($name in $requiredScripts) {
        $file = Get-Item -LiteralPath (Join-Path (Join-Path $src 'tools') $name) -ErrorAction Stop
        $tokens = $null
        $parseErrors = $null
        $null = [System.Management.Automation.Language.Parser]::ParseFile($file.FullName,[ref]$tokens,[ref]$parseErrors)
        if ($parseErrors.Count -gt 0) {
            foreach ($parseError in $parseErrors) {
                Write-Host "$($file.Name):$($parseError.Extent.StartLineNumber): $($parseError.Message)" -ForegroundColor Red
            }
            throw "PowerShell syntax validation failed: $($file.FullName)"
        }
    }
    Write-Host 'Required PowerShell scripts passed syntax validation.'
    $script = Join-Path $src 'tools\setup-windows.ps1'
    $argLine = '-NoProfile -ExecutionPolicy Bypass -File "' + $script + '" -SourceRoot "' + $src + '"'
    $proc = Start-Process -FilePath "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -ArgumentList $argLine -NoNewWindow -PassThru -RedirectStandardOutput $stdout -RedirectStandardError $stderr
    # Cache a native handle before the process exits (PS 5.1 may otherwise lose ExitCode).
    $null = $proc.Handle
    $done=0; $activity='Starting setup'; $package=''; $local=''; $lastPackage=''; $lastDone=-1; $lastAction=''; $tick=0
    while (-not $proc.HasExited) {
        if (Test-Path $events) {
            $event = Get-Content -LiteralPath $events -Tail 1 -ErrorAction SilentlyContinue
            if ($event -match '^(\d+)\|(.+)$') {
                $done = [Math]::Min(27,[int]$Matches[1])
                $activity = $Matches[2]
            }
        }
        if ($done -ne $lastDone) { $package=''; $local=''; $lastAction=''; $lastDone=$done }
        # Craft's detailed log records package/action and real Ninja task counters.
        # Console output is also retained even if the transcript omits native output.
        $tail = @()
        if (Test-Path $craftLog) { $tail = @(Get-Content -LiteralPath $craftLog -Tail 100 -ErrorAction SilentlyContinue) }
        if ($tail.Count -eq 0 -and (Test-Path $stdout)) { $tail = @(Get-Content -LiteralPath $stdout -Tail 40 -ErrorAction SilentlyContinue) }
        foreach ($line in $tail) {
            if ($line -match 'Handling package:\s*([^,]+),\s*action:\s*(\w+)') {
                if ($package -ne $Matches[1]) { $local='' }
                $package=$Matches[1]; $lastAction=$Matches[2]
            } elseif ($line -match '\*\*\* Action:\s*([\w-]+)\s+for\s+([^*]+)') {
                $action=$Matches[1]; $name=$Matches[2].Trim()
                if ($name -ne $package -or $action -ne $lastAction) { $local='' }
                $package=$name; $lastAction=$action
            }
            if ($line -match '\[(\d+)/(\d+)\]') {
                $n=[int]$Matches[1]; $total=[int]$Matches[2]
                if ($total -gt 0 -and $n -le $total) { $local = "Ninja tasks $n/$total ($([int][Math]::Floor(100*$n/$total))%)" }
            }
        }
        $pct=[int][Math]::Floor(100*$done/28)
        $filled=[int][Math]::Floor($pct/5)
        $bar=('#'*$filled)+('.'*(20-$filled))
        $spin=@('|','/','-','\')[$tick%4]; $tick++
        $status="$spin [$bar] $pct% | $done/28 checkpoints | $($timer.Elapsed.ToString('hh\:mm\:ss'))"
        $detail=$activity
        if ($package -and $done -ge 3 -and $done -lt 22) { $detail += " | $package $lastAction" }
        if ($local -and $done -ge 3 -and $done -lt 22) { $detail += " | $local" }
        Write-Progress -Id 1 -Activity 'PLASMA FOR WINDOWS - overall checkpoints' -Status $status -CurrentOperation $detail -PercentComplete $pct
        Start-Sleep -Seconds 1
        $proc.Refresh()
    }
    $proc.WaitForExit()
    $exitCode = $proc.ExitCode
    if ($null -eq $exitCode) { $exitCode = 'unavailable' }
    Write-Progress -Id 1 -Activity 'Plasma build' -Completed
    $finalEvent = if (Test-Path $events) { Get-Content -LiteralPath $events -Tail 1 }
    if ($exitCode -eq 0 -and $finalEvent -match '^28\|') {
        Write-Host '100% - build completed and runtime archive verified.' -ForegroundColor Green
        Write-Host (Join-Path $src 'vm-package\plasma-vm.zip')
    } else {
        Write-Host "Build stopped (exit $exitCode). Existing build/cache retained." -ForegroundColor Red
        if (Test-Path $stdout) { Get-Content -LiteralPath $stdout -Tail 18 | ForEach-Object { Write-Host $_ } }
        if (Test-Path $stderr) { Get-Content -LiteralPath $stderr -Tail 30 | ForEach-Object { Write-Host $_ } }
        if (Test-Path $craftLog) {
            Get-Content -LiteralPath $craftLog -Tail 250 | Select-String -Pattern 'fatal error|error [A-Z]+\d+|FAILED|CMake Error|Traceback|ERROR ' | Select-Object -Last 12 | ForEach-Object { Write-Host $_.Line }
        }
        if (Test-Path $craftLog) {
            $traceTail = @(Get-Content -LiteralPath $craftLog -Tail 150)
            $traceStart = -1
            for ($i=0; $i -lt $traceTail.Count; $i++) {
                if ($traceTail[$i] -match 'Traceback \(most recent call last\)') { $traceStart = $i }
            }
            if ($traceStart -ge 0) {
                Write-Host 'Last Python traceback:'
                $traceTail[$traceStart..($traceTail.Count-1)] | ForEach-Object { Write-Host $_ }
            }
        }
        Write-Host "Detailed log: $craftLog"
        exit 1
    }
} finally {
    Write-Progress -Id 1 -Activity 'Plasma build' -Completed
    $lock.Dispose()
}
