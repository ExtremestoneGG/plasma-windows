# SPDX-License-Identifier: GPL-2.0-only
# Read-only monitor inventory. No work-area or registry changes.
[CmdletBinding()]
param([string]$OutputPath = (Join-Path $env:TEMP 'plasma-displays.json'))
$ErrorActionPreference = 'Stop'
if (-not ('PlasmaDisplayProbe' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
public static class PlasmaDisplayProbe {
    [StructLayout(LayoutKind.Sequential)]
    public struct Rect { public int Left, Top, Right, Bottom; }
    [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)]
    private struct MonitorInfo {
        public int Size; public Rect Bounds, WorkArea; public uint Flags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst=32)] public string Device;
    }
    public class Display {
        public string Device {get;set;}
        public bool Primary {get;set;}
        public Rect Bounds {get;set;}
        public Rect WorkArea {get;set;}
    }
    private delegate bool MonitorCallback(IntPtr monitor, IntPtr dc, IntPtr rect, IntPtr data);
    [DllImport("user32.dll", SetLastError=true)]
    private static extern bool EnumDisplayMonitors(IntPtr dc, IntPtr clip, MonitorCallback callback, IntPtr data);
    [DllImport("user32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
    private static extern bool GetMonitorInfo(IntPtr monitor, ref MonitorInfo info);
    [DllImport("user32.dll", SetLastError=true)]
    private static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
    public static Display[] Read() {
        IntPtr previous = SetThreadDpiAwarenessContext(new IntPtr(-4));
        if (previous == IntPtr.Zero) throw new System.ComponentModel.Win32Exception();
        try {
            var result = new List<Display>();
            bool failed = false;
            MonitorCallback callback = delegate(IntPtr monitor, IntPtr dc, IntPtr rect, IntPtr data) {
                var info = new MonitorInfo(); info.Size = Marshal.SizeOf(typeof(MonitorInfo));
                if (!GetMonitorInfo(monitor, ref info)) { failed = true; return false; }
                result.Add(new Display { Device=info.Device, Primary=(info.Flags & 1)!=0,
                    Bounds=info.Bounds, WorkArea=info.WorkArea });
                return true;
            };
            if (!EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, callback, IntPtr.Zero) || failed)
                throw new InvalidOperationException("Monitor enumeration failed.");
            return result.ToArray();
        } finally { SetThreadDpiAwarenessContext(previous); }
    }
}
'@
}
$displays = @([PlasmaDisplayProbe]::Read() | ForEach-Object {
    [pscustomobject]@{ Device=$_.Device; Primary=$_.Primary;
        Bounds=[pscustomobject]@{ Left=$_.Bounds.Left; Top=$_.Bounds.Top; Right=$_.Bounds.Right; Bottom=$_.Bounds.Bottom };
        WorkArea=[pscustomobject]@{ Left=$_.WorkArea.Left; Top=$_.WorkArea.Top; Right=$_.WorkArea.Right; Bottom=$_.WorkArea.Bottom } }
})
$result = [pscustomobject]@{ CapturedUtc=[DateTime]::UtcNow.ToString('o'); CoordinateSpace='Per-monitor DPI aware native screen coordinates'; Displays=$displays }
$result | ConvertTo-Json -Depth 6 | Set-Content -Path $OutputPath -Encoding UTF8
$result | ConvertTo-Json -Depth 6
