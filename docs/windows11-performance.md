# Windows 11 performance and compatibility charter

This is an independent fork of [ChPu437/plasma-windows](https://github.com/ChPu437/plasma-windows), derived from KDE Plasma. Preserve upstream history, copyright and component licenses. The original root LICENSE is retained. The pinned KDE/Qt sources and canonical patch workflow remain authoritative.

## Scope

Primary target: Windows 11 x86-64, including Pro; validate exact OS build, GPU driver, refresh rate and DPI. Keep native Win32, Windows NT, DWM, security, Windows app model and native graphics APIs. No WSL, replacement compositor, GNOME layout, redesigned shell or compulsory custom theme. Keep Plasma package identifiers, QML imports, themes, configuration formats and upstream APIs where feasible. Never disable features merely to improve a benchmark. Dolphin is optional until it is compared with Explorer. No registry or shell changes on the physical development host.

The upstream Windows 10 milestones in historical documents are baseline history, not the fork's new target. First reproduce upstream on a disposable Windows 11 VM with Explorer still running. Shell replacement requires separate VM acceptance and rollback tests. Physical hardware benchmarking starts with non-destructive coexistence; compare replacement only in a safe dedicated test environment.

## Static audit (2026-12-10; not runtime verified)

- tools/plasma-common.cmd forces QT_QUICK_BACKEND=software. Preserve that default. Add explicit PLASMA_RENDERER=auto for experiments; Qt selects the normal backend, optionally use QSG_RHI_BACKEND=d3d11. Verify actual backend via QSG_INFO=1 and logs, not the requested setting. Test transparency, popups, scaling, icons, wallpaper, third-party QML, thumbnails, device reset, fullscreen and idle. Revert to software if hardware fails. GPU use may increase while CPU decreases; measure combined cost.
- pc_mirror_data recursively copies packages on startup. Audit file I/O, package precedence and user customizations before incremental synchronization. Never overwrite user-installed content or use timestamps as the sole integrity check.
- pc_rebuild_ksycoca uses --noincremental; development bootstrap regenerates application bridges. Profile startup, then implement correct invalidation for install/uninstall/rename, locale, schema and version changes. Preserve native app discovery.
- start-plasma-session.cmd calls pc_start_services (starts kded6) and then invokes kded6 in the foreground. Check service ownership and duplicate startup; change only after validating D-Bus readiness and process lifecycle.
- Existing KWindowSystem WinEvent hooks, 2-second metadata refresh and thumbnail caching are upstream improvements; measure before changing. Test title/icon changes, minimized windows, UWP, stale HWNDs and multi-monitor work areas.
- Audit debug log frequency, synchronous I/O, tray bridge and watchdog wakeups. Never drop failure diagnostics. Bound caches without breaking visible assets.
- Verify package manifest and patch list consistency (some newer patches exist in the tree but are absent from the pinned manifest). Rebuild clean under Craft per upstream instructions before touching canonical patches.
- Upstream has deliberately omitted applets, runners and Linux data engines. A lightweight build must not become a permanently reduced compatibility build. Restore portable functionality as needed, add native providers for missing platform data, and make expensive optional features demand-driven only where lifecycle semantics permit.

## Rice compatibility matrix

Track each exact package version, source/license, Plasma version, install path, dependencies, screenshot parity, error logs, idle cost and status: untested / works / partial / blocked. Do not claim any package works until tested.

| Class | First tests | Potential blockers |
|---|---|---|
| Plasma themes / colors / icons | stock Breeze, then community packages | SVG rendering, theme lookup, icon loaders |
| Look-and-feel and panel layouts | install, apply, export, restart, undo | omitted applets, absolute Linux paths |
| QML plasmoids and wallpapers | stock, then third-party | unavailable QML modules, data engines, scripts |
| Native plugins | build from source against pinned Qt/KF6 | Linux ELF binaries cannot load; ABI/API and OS-specific code |
| KWin scripts/effects | detect and report | DWM does not expose equivalent compositor APIs for all features |
| Fonts/cursors | install and render | system format and platform differences |

Never execute arbitrary community code automatically. Inspect packages and test untrusted widgets in the VM. Keep Windows-specific fixes below QML when possible. No blanket promises for arbitrary Linux rices.

## Benchmark protocol

Use tools/benchmark-shell.ps1 to collect process CPU (percent of total logical CPU capacity), private bytes and working set (not additive physical RAM). Record OS/driver, shell build, hardware, power plan, renderer, screen mode, loaded theme, background apps and workload. Compare stock Explorer, upstream Plasma software, fork software, fork auto under identical conditions; coexistence is a separate diagnostic, not a replacement baseline. At least three repetitions per condition; warm up 60 seconds, then capture 120 seconds idle and identical interaction workloads. No Windows services disabled to manufacture a gain. Include all shell-related processes and report DWM separately; identify extra process names and pass -ExtraProcessNames. Samples with missing CPU deltas or process churn must be flagged; short-lived processes may be missed by sampling. Use ETW/WPR/WPA or equivalent for CPU stacks, GPU engine utilization, disk I/O, energy, and startup. Use PresentMon for frame-time distributions in UI/game tests when applicable. Collect median/p95 and variability; no percentage claims until measured. Test game frametime, 1% lows, native notifications and tray, task switching, DPI, suspend/resume, lock/unlock, display hotplug, recovery and customizations.

## First gates

1. Reproducible pinned build + static patch verification; no unreviewed changes to upstream source patches.
2. Windows 11 coexistence smoke test + renderer A/B; log actual graphics backend.
3. Stock and community package compatibility matrix.
4. CPU, memory, GPU and I/O profiling; prioritize measured hot paths and small reversible changes.
5. VM shell replacement/recovery and native feature parity; no forced system modifications.
6. Repeat benchmarks after each change, then release only validated configurations.

No Windows build, runtime or measured performance gain is claimed by this initial commit.
