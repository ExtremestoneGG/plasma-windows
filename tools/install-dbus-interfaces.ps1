# SPDX-License-Identifier: GPL-2.0-only
# Install real KDE D-Bus interface declarations, not a KWin compositor.
param([Parameter(Mandatory=$true)][string]$CraftRoot)
$ErrorActionPreference = 'Stop'
$version = 'v6.7.4'
$data = Join-Path $CraftRoot 'bin\data\dbus-1\interfaces'
$cmake = Join-Path $CraftRoot 'lib\cmake'
$work = Join-Path $CraftRoot 'build\fork-dbus-interfaces'
New-Item -ItemType Directory -Force -Path $data,$cmake,$work | Out-Null
function Get-KdeFile([string]$Repo,[string]$Source,[string]$Destination) {
    $url = "https://raw.githubusercontent.com/KDE/$Repo/$version/$Source"
    $tmp = "$Destination.download"
    Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $tmp
    if ((Get-Item -LiteralPath $tmp).Length -eq 0) { throw "Empty interface source: $url" }
    Move-Item -LiteralPath $tmp -Destination $Destination -Force
}
$xml = @{
    'org.kde.KWin.xml' = 'src/org.kde.KWin.xml'
    'org.kde.kwin.Compositing.xml' = 'src/org.kde.kwin.Compositing.xml'
    'org.kde.kwin.Effects.xml' = 'src/org.kde.kwin.Effects.xml'
    'org.kde.KWin.NightLight.xml' = 'src/plugins/nightlight/org.kde.KWin.NightLight.xml'
}
foreach ($name in $xml.Keys) { Get-KdeFile 'kwin' $xml[$name] (Join-Path $data $name) }
Get-KdeFile 'kscreenlocker' 'dbus/org.freedesktop.ScreenSaver.xml' (Join-Path $data 'kf6_org.freedesktop.ScreenSaver.xml')
$generator = @(Get-ChildItem -LiteralPath $CraftRoot -Filter qdbuscpp2xml.exe -File -Recurse -ErrorAction SilentlyContinue | Where-Object { $_.FullName -notmatch '\\(build|download|image-[^\\]+)\\' } | Select-Object -First 1)
if (-not $generator) { throw 'Qt qdbuscpp2xml.exe is missing; install Qt D-Bus development tools.' }
$headers = @{
    'org.kde.kwin.VirtualKeyboard.xml' = 'src/virtualkeyboard_dbus.h'
    'org.kde.KWin.TabletModeManager.xml' = 'src/tabletmodemanager.h'
}
foreach ($name in $headers.Keys) {
    $header = Join-Path $work ([IO.Path]::GetFileName($headers[$name]))
    Get-KdeFile 'kwin' $headers[$name] $header
    $out = Join-Path $data $name
    & $generator[0].FullName -A -o $out $header
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path $out)) { throw "Could not generate $name" }
    [xml]$parsed = Get-Content $out -Raw
    if (-not $parsed.node.interface) { throw "Generated interface is empty: $name" }
}
# Configure the same path variables consumed by KDE CMake. No runtime service
# is claimed: Windows has no KWin D-Bus server, and no binary is impersonated.
$dir = $data.Replace('\','/')
$kwinDir = Join-Path $cmake 'KWinDBusInterface'
$screenDir = Join-Path $cmake 'ScreenSaverDBusInterface'
New-Item -ItemType Directory -Force -Path $kwinDir,$screenDir | Out-Null
$variables = @{
    KWIN_INTERFACE='org.kde.KWin.xml'
    KWIN_COMPOSITING_INTERFACE='org.kde.kwin.Compositing.xml'
    KWIN_EFFECTS_INTERFACE='org.kde.kwin.Effects.xml'
    KWIN_VIRTUALKEYBOARD_INTERFACE='org.kde.kwin.VirtualKeyboard.xml'
    KWIN_TABLETMODE_INTERFACE='org.kde.KWin.TabletModeManager.xml'
    KWIN_NIGHTLIGHT_INTERFACE='org.kde.KWin.NightLight.xml'
}
$lines = foreach ($key in $variables.Keys) { 'set({0} "{1}/{2}")' -f $key,$dir,$variables[$key] }
[IO.File]::WriteAllLines((Join-Path $kwinDir 'KWinDBusInterfaceConfig.cmake'),[string[]]$lines,(New-Object Text.UTF8Encoding($false)))
[IO.File]::WriteAllText((Join-Path $screenDir 'ScreenSaverDBusInterfaceConfig.cmake'),('set(SCREENSAVER_DBUS_INTERFACE "{0}/kf6_org.freedesktop.ScreenSaver.xml")' -f $dir),(New-Object Text.UTF8Encoding($false)))
Write-Host 'KDE client interface declarations installed. No Linux compositor was installed.'
