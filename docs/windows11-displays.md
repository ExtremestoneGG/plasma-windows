# Multi-monitor engineering

Static audit: plasma-workspace patch 0004 multiplies global Qt coordinates by a screen's DPR. On Windows Qt's logical desktop origins need not scale this way, so mixed DPI and negative origins can select incorrect physical coordinates. Each panel resets work area independently; hiding a panel may undo other reservations. Patch 0006's zero-delay timer coalesces a single event-loop turn, not necessarily a whole animation.

## Proposed native integration (not implemented)

Use MonitorFromWindow, GetMonitorInfoW and GetWindowRect in per-monitor-aware context. Aggregate reservations by monitor, intersect panel rectangles with monitor bounds, retain original work areas, avoid redundant SPI_SETWORKAREA broadcasts, and restore on removal/exit. Recalculate on topology, DPI and relevant panel changes using bounded coalescing. Investigate SHAppBarMessage in coexistence; an independent shell may need appbar server semantics. Keep original Qt/Plasma screen abstraction, DWM and native compositor. Do not edit canonical KDE patches until pinned source can be built and validated.

## Diagnostic

Run tools/display-diagnostics.ps1 before, during and after preview with distinct -OutputPath files. It reads physical monitor and work-area rectangles via Win32 with temporary per-monitor DPI awareness. Record scale and refresh rate manually; the script does not measure either. This is a diagnostic, not a fix.

## Acceptance

Single monitor, two monitors, 100%/150% mixed DPI, negative X/Y origins, vertical arrangement, primary swap, independent panels, multiple panels on one screen, autohide, popup alignment, maximized and fullscreen windows, hotplug, sleep/resume, laptop lid and 60/180 Hz mixed refresh. Validate wallpaper/widgets and layout persistence; compare restored work areas after exit.

References: https://learn.microsoft.com/en-us/windows/win32/gdi/positioning-objects-on-multiple-display-monitors ; https://learn.microsoft.com/en-us/windows/win32/shell/application-desktop-toolbars ; https://doc.qt.io/qt-6/highdpi.html
