# Read-only shell sampler. Windows PowerShell 5.1 or later.
[CmdletBinding()]
param(
    [ValidateSet('Explorer','PlasmaSoftware','PlasmaAuto','Coexistence','Other')]
    [string]$Scenario = 'Other',
    [ValidateRange(1,3600)][int]$Seconds = 120,
    [ValidateRange(250,10000)][int]$IntervalMs = 1000,
    [string]$OutputDirectory = (Join-Path $env:TEMP ('plasma-benchmark-' + [DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss-fff'))),
    [string[]]$ExtraProcessNames = @()
)
$ErrorActionPreference = 'Stop'
$names = @('explorer','StartMenuExperienceHost','ShellExperienceHost','SearchHost','SearchApp','SearchUI',
    'ShellHost','TextInputHost','RuntimeBroker','Widgets','WidgetService','dwm','plasmashell',
    'dbus-daemon','kded6','kactivitymanagerd','trayhost','shellswitch','krunner','kbuildsycoca6',
    'dolphin','kioworker','kio_worker','titlebar','titlebar-qml','kwalletd6','kglobalacceld') + $ExtraProcessNames
$names = @($names | Sort-Object -Unique)
$sessionId = (Get-Process -Id $PID).SessionId
$logical = [Environment]::ProcessorCount
$clock = [Diagnostics.Stopwatch]::StartNew()
New-Item -ItemType Directory -Path $OutputDirectory -Force | Out-Null
$rows = New-Object 'System.Collections.Generic.List[object]'
$totals = New-Object 'System.Collections.Generic.List[object]'
function Get-Role([string]$Name) {
    if ($Name -eq 'dwm') { return 'DWM' }
    if ($Name -in @('explorer','StartMenuExperienceHost','ShellExperienceHost','SearchHost','SearchApp','SearchUI','ShellHost','TextInputHost','RuntimeBroker','Widgets','WidgetService')) { return 'WindowsRelated' }
    return 'PlasmaOrExtra'
}
function Get-Snapshot {
    $map = @{}
    foreach ($p in @(Get-Process -Name $names -ErrorAction SilentlyContinue)) {
        try {
            if ($p.SessionId -ne $sessionId) { continue }
            $start = $p.StartTime.ToUniversalTime().Ticks
            $cpu = $p.TotalProcessorTime.TotalSeconds
            $map["$($p.Id):$start"] = [pscustomobject]@{
                Name=$p.ProcessName; Id=$p.Id; StartTicks=$start; Cpu=$cpu;
                PrivateBytes=$p.PrivateMemorySize64; WorkingSetBytes=$p.WorkingSet64
            }
        } catch { Write-Verbose "Process unavailable: $($p.Id)" }
        finally { $p.Dispose() }
    }
    return $map
}
$previous = Get-Snapshot
$previousAt = $clock.Elapsed.TotalSeconds
$startAt = $previousAt
$sample = 0
while (($clock.Elapsed.TotalSeconds - $startAt) -lt $Seconds) {
    Start-Sleep -Milliseconds $IntervalMs
    $current = Get-Snapshot
    $now = $clock.Elapsed.TotalSeconds
    $elapsed = $now - $previousAt
    $sample++
    $exited = @($previous.Keys | Where-Object { -not $current.ContainsKey($_) }).Count
    $slice = New-Object 'System.Collections.Generic.List[object]'
    foreach ($key in $current.Keys) {
        $p = $current[$key]
        $cpuPct = $null
        if ($previous.ContainsKey($key) -and $elapsed -gt 0) {
            $delta = $p.Cpu - $previous[$key].Cpu
            if ($delta -ge 0) { $cpuPct = [Math]::Round(100 * $delta / ($elapsed * $logical), 4) }
        }
        $entry = [pscustomobject]@{
            Scenario=$Scenario; Sample=$sample; ElapsedSeconds=[Math]::Round($now-$startAt,3);
            IntervalSeconds=[Math]::Round($elapsed,3); Process=$p.Name; PID=$p.Id; StartTicks=$p.StartTicks;
            Role=(Get-Role $p.Name); CpuPercentTotal=$cpuPct; PrivateBytes=$p.PrivateBytes; WorkingSetBytes=$p.WorkingSetBytes
        }
        $rows.Add($entry)
        $slice.Add($entry)
    }
    foreach ($role in @('DWM','WindowsRelated','PlasmaOrExtra')) {
        $group = @($slice | Where-Object { $_.Role -eq $role })
        $known = @($group | Where-Object { $null -ne $_.CpuPercentTotal })
        $sum = ($known | Measure-Object CpuPercentTotal -Sum).Sum
        $totals.Add([pscustomobject]@{
            Scenario=$Scenario; Sample=$sample; ElapsedSeconds=[Math]::Round($now-$startAt,3);
            Role=$role; ProcessCount=$group.Count; CpuPercentKnown=[double]$sum;
            MissingCpuCount=($group.Count-$known.Count); ExitedSincePreviousAllRoles=$exited;
            PrivateBytes=[long](($group | Measure-Object PrivateBytes -Sum).Sum);
            WorkingSetBytes=[long](($group | Measure-Object WorkingSetBytes -Sum).Sum)
        })
    }
    $previous = $current
    $previousAt = $now
}
$rows | Export-Csv -Path (Join-Path $OutputDirectory 'process-samples.csv') -NoTypeInformation -Encoding UTF8
$totals | Export-Csv -Path (Join-Path $OutputDirectory 'group-samples.csv') -NoTypeInformation -Encoding UTF8
[pscustomobject]@{
    Scenario=$Scenario; CapturedUtc=[DateTime]::UtcNow.ToString('o'); OS=[Environment]::OSVersion.VersionString;
    LogicalProcessors=$logical; SessionId=$sessionId; RequestedSeconds=$Seconds; SampleCount=$sample;
    IntervalMs=$IntervalMs; ProcessNames=$names; RendererEnvironment=$env:PLASMA_RENDERER;
    QtQuickBackendEnvironment=$env:QT_QUICK_BACKEND; RhiBackendEnvironment=$env:QSG_RHI_BACKEND;
    Note='Process names are a starting inventory, not exclusive shell ownership. RuntimeBroker may belong to other apps. GPU is not measured. Environment is the sampler environment, not proof of the shell renderer. Working sets can double-count shared pages; private bytes measure commit, not physical RAM.'
} | ConvertTo-Json -Depth 4 | Set-Content -Path (Join-Path $OutputDirectory 'metadata.json') -Encoding UTF8
Write-Output "Samples saved to $OutputDirectory"
