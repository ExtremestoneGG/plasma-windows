# One-command full build (experimental)

From CMD:

    curl.exe -fL https://raw.githubusercontent.com/ExtremestoneGG/plasma-windows/master/tools/setup-windows.ps1 -o "%TEMP%\plasma-setup.ps1" && powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%TEMP%\plasma-setup.ps1"

The default path now attempts the actual KDE Plasma build, not the Qt test shell. It fixes the stale patch manifest, checks the source, installs missing tools, reconstructs recipes against the historical Craft blueprint revision 61e2618c29fa27f5ce76f7b1d14907462ef6d272, compiles modified frameworks, workspace and desktop, then builds native plugins and the VM package. It stops at the first real error. No full Windows build has been executed yet. Source hashes are now registered with Craft, and a separate stage installs real KWin/ScreenSaver client declarations. The notification manager's unused Linux libkscreen dependency is conditionally removed for Windows, retaining Qt's screen tracking. Dependency graph, patches, SDK and runtime still need build verification. The historical Craft cache may be unavailable and a large source build may be necessary. No installer, shell replacement or automatic launch is performed.

Paths: D:\Projects\plasma-windows, D:\Projects\CraftRoot, D:\Projects\PlasmaTools and D:\Projects\PlasmaLogs. At least 40 GB free on D: is a preliminary floor, not a guarantee; Visual Studio may install shared files on C:. Existing source checkout is not overwritten. If downloaded with the old setup, move D:\Projects\plasma-windows aside before running, or git pull if it is a clean clone. Keep the first failing log and rerun after a fix. Never install the unvalidated shell on a physical host.

## Python recovery

The setup uses a quote-safe interpreter probe compatible with Windows PowerShell 5.1. If no working x64 Python is found, it downloads the official CPython 3.12.10 NuGet package into the dedicated `D:\Projects\PlasmaTools\Python312` directory and bootstraps pip if needed. It no longer invokes Winget for Python. Existing Python installations and registry entries are left alone. The package is a build tool, not a system-wide Python install. See https://docs.python.org/3.12/using/windows.html#the-nuget-org-packages and https://www.nuget.org/packages/python/3.12.10. This recovery path is not yet runtime-tested on Windows.

## Recover an interrupted Craft bootstrap

The historical Craft recipe for liblzma 5.2.3 uses an obsolete HTTP URL. The setup now preloads the exact source archive from HTTPS mirrors into Craft's download cache and checks the original pinned SHA256. No hash check is disabled. This old liblzma is retained solely for compatibility with the experimental historical bootstrap; update and security review before distributing runtime packages. If craft-tmp/bin/craft.py and etc/CraftSettings.ini exist, setup resumes the existing package transaction rather than restarting the upstream wizard (which refuses a nonempty prefix). Installed packages, downloaded archives and partial bootstrap files are preserved. Optional bootstrap shelf setup is skipped during recovery. Windows recovery still requires validation.

## CPython 3.14.6 bootstrap recovery

Craft's historical Python recipe still builds vendored zlib-ng, mpdecimal and zstd, but does not fetch their sources. Setup now clones the exact CPython source-deps tags and verifies their pinned commits, uses a persistent EXTERNALS_DIR (as supported by CPython PCbuild/python.props), and resumes the same bootstrap transaction. It does not replace the host Python or clear Craft's installed package database. Detailed Craft logs are directed to PlasmaLogs with a separate filename. These changes are source-reviewed but not yet tested on Windows.

## Progress UI (PowerShell 5.1)

`tools/start-progress.ps1 -Revision <commit>` downloads an immutable source snapshot, retains the existing CraftRoot, and launches setup with a checkpoint progress bar. Overall percent means 28 completed checkpoints, not percent of wall-clock time; Ninja task counts are local compiler progress only. Output and errors are redirected to separate logs; detailed Craft logs are also retained. The wrapper checks for active build processes and refuses concurrent runs. The build invokes the Craft CLI by its explicit path to avoid PowerShell's case-insensitive CraftRoot/CRAFT_ROOT conflict. No Windows shell settings are changed. Windows runtime validation is still required.

## Patch encoding recovery (V7)

The overlay reader now detects UTF-8 (including BOM), UTF-16 and UTF-32 BOMs, normalizes newlines and patch path separators, checks manifest hashes and checks all patch files before writing recipe overlays. Recipe text is generated and parsed before the recipe write pass. The original source patches are left unchanged; existing partial overlays can be regenerated using the same pinned blueprint checkout. The progress wrapper retains the process handle and reports longer error tails. No Windows end-to-end build has been performed by the maintainer.

## Blueprint overlap recovery (V8)

The bootstrap installs a newer Craft core, which now contains libs/libzstd; the historical KDE recipe tree also contains it. The Craft loader rejects the duplicate. The build preflight detects matching recipe paths in both roots, preserves the current core's recipe, and moves the redundant legacy leaf directory into `CraftRoot/plasma-blueprint-overlap-backup` outside both scanned roots. It refuses unexpected KDE category collisions and nested recipes rather than deleting them. The installed package database, downloads and compiled files are not reset. The current core master and pinned KDE blueprint trees were compared; libzstd is the one known exact duplicate. Windows execution is not yet validated.

## Qualified recipe names (V9)

The historical `libs/qt/qtbase` package is a virtual alias that forwards to `libs/qt6/qtbase`, not a second Qt implementation. All 16 explicit build targets now use full recipe paths. The build checks the recipe files exist and runs Craft's `--probe` dependency plan for the full target list before compiling Qt. Existing aliases are preserved because KDE recipes rely on them. The original cache and package database remain in place. The probe detects recipe resolution errors, not CMake or compiler failures; Windows execution remains unverified.

## Matched Craft core and KDE recipes (V10)

The historical Craft bootstrap initially ran the pinned August core, but the bootstrap package `craft/craft-core` subsequently checked out master. Newer Craft moved compiler properties to nested flags, making the historical Qt recipes incompatible (`isAndroid` and related APIs). The build now pins the actual installed Craft core to the original August revision, saves a Git recovery ref and a copy of the install database before switching, and restores the historical libzstd recipe if V8 had archived it. Both historical and current InstallDB code use the same table layout. No installed dependency, cache, or build directory is intentionally removed. Daily recipe updates remain disabled; the full dependency probe runs again. The launcher includes the final Python traceback in failure output. The change is source-reviewed but not yet Windows-tested.

## Freeze repository updater packages (V11)

Pinning Git HEAD alone does not prevent Craft's `virtual/base` from requesting its repository updater packages. The historical core uses `[BlueprintVersions]EnableDailyUpdates` and supports per-call `--options <recipe>.ignored=True`. All full-build and dependency-probe invocations now explicitly disable daily updates and exclude only `craft/craft-core` and `craft/craft-blueprints-kde` from dependency scheduling after their actual checkouts have been provisioned and verified. Both repository HEADs are checked before and after each invocation. The real Qt/KDE libraries and other dependencies remain enabled. V10's rollback backup and pin recovery remain intact. The pinned upstream source was inspected; Windows execution is still unverified.

## Meson MSVC capture recovery (V12)

The V11 log showed MSVC `cl /?` exited successfully but Meson 1.9.0 returned None for captured output, causing a crash in compiler detection. The precise underlying pipe/reader failure is not visible in the excerpt. V12 conservatively works around it for fully captured Windows subprocesses using binary temporary files and tolerant decoding, retaining the original installed Meson module. Only the dedicated Craft installation of Meson 1.9.0 is modified. It installs/reuses Meson before Qt and runs a tiny native C compile/link test using Craft's actual environment; if this fails the full build is not started. No compiled packages or downloads are deleted. Source-reviewed only; Windows validation is pending.

## Qt short paths (V13)

Qt's Craft pattern requires `[ShortPath] DriveLetter`, which was commented out in the historical template. The build now checks occupied filesystem and network drive letters, selects a free letter (prefer an existing configured letter or Z:), and tests a temporary SUBST mapping before compiling. A configured existing mapping into the dedicated Craft build tree can be reused. The selected value is written to CraftSettings.ini with a backup and passed explicitly to each pinned Craft call. No drive unrelated to this build is intentionally disconnected. The alias does not relocate any files or delete the Qt download. Windows execution remains to be validated.

## V14: repair generated PowerShell source

V13's generated build script was corrupted by replacement-string expansion at regex end anchors. V14 starts from the intact V12 script and inserts the short-path helper literally. The launcher also parses every tool PowerShell script with the Windows PowerShell parser before running setup. Existing CraftRoot, package database and downloads remain unchanged. Source integrity checks were performed; Windows parser and full build validation still depend on execution on Windows.

## V15: scope syntax preflight to the build entry points

V14's Windows parser correctly caught a pre-existing syntax defect in the legacy destructive `rebuild-from-clean.ps1` maintenance utility, which is not invoked by the resumable installer. V15 validates the launcher, setup, build and D-Bus interface scripts, and still refuses to run if any of those are missing or invalid. The legacy helper remains unmodified and must not be used for this build. The Qt ShortPath fix is retained unchanged from V14. The existing Craft root is preserved; Windows execution remains to be validated.
