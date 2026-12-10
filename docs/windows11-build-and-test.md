# Windows 11 build, preview, benchmarking and recovery

Source-only, not validated on Windows 11. The inherited repository is a Craft patch collection, not a standalone Plasma build. Root CMake builds early probes. Use a disposable VMware Windows 11 x64 VM, snapshot before any preview. Preview can modify per-user data and work areas even without a shell registry change.

## Toolchain

Install Git, Visual Studio 2022 Build Tools (Desktop development with C++, MSVC v143 x64), Windows SDK (parent uses 10.0.19041), CMake, Ninja and KDE Craft using https://develop.kde.org/docs/getting-started/building/craft/craft-windows/ (MSVC x64). Use short paths without spaces; the parent runtime has a compiled-in D:\Projects\CraftRoot prefix. Ensure adequate disk space for sources and dependencies.

In PowerShell:

    git clone https://github.com/ExtremestoneGG/plasma-windows.git D:\Projects\plasma-windows
    cd D:\Projects\plasma-windows
    $env:CRAFT_ROOT = 'D:\Projects\CraftRoot'
    . D:\Projects\CraftRoot\craft\craftenv.ps1
    powershell -NoProfile -File tools\bootstrap.ps1 -CraftRoot $env:CRAFT_ROOT

**Known blocker:** The parent uses locally modified Craft recipes (platform restrictions, patchToApply, pinned versions, optional flags) and a manual kactivitymanagerd build. Full recipes are not in this repository. The manifest lists a missing kauth patch and omits newer workspace patches. The stricter preflight intentionally fails on discrepancies. Reconcile against patches/PATCHES.md, upstream-versions.json and the historical upstream README; do not invent missing patches or bypass checks. Pin Qt 6.11.1, KF 6.28.0 and Plasma 6.7.4, verify tarball hashes, register correct patch order, reproduce the manual component. A fully automated fresh build is not available yet.

Once recipes are prepared, run bootstrap with -Sync and ensure exit 0. Build via Craft in dependency order (craft --no-cache <package>, e.g. plasma-workspace and plasma-desktop). From x64 MSVC developer prompt, build native plugins with tools/build-applets.cmd, tools/build-startmenu.cmd and tools/build-trayhost.cmd; follow upstream notes for remaining components. Verify all exit codes and binaries. A successful preflight is not proof of compilation.

## Package and preview

Only after successful build, from cmd.exe in checkout:

    set "CRAFT_ROOT=D:\Projects\CraftRoot"
    tools\make-vm-package.cmd

Runtime ZIP is under vm-package. Includes shared launch script, translations, diagnostic and benchmark. Extract to D:\Projects\CraftRoot in a clean test VM to match compiled paths; do not overwrite an existing installation. Verify bin\plasmashell.exe and plasma-common.cmd exist. Audit all component licenses and corresponding source before public redistribution.

From cmd.exe in extracted runtime:

    set "CRAFT_ROOT=D:\Projects\CraftRoot"
    set "PLASMA_RENDERER=software"
    deploy-vm.cmd

For a separate preview after ending previous session (sign out/in or revert snapshot):

    set "PLASMA_RENDERER=auto"
    set "QSG_RHI_BACKEND=d3d11"
    set "QSG_INFO=1"
    deploy-vm.cmd

Qt normally uses D3D11 for Qt Quick on Windows. Check actual backend in debug logs; setting a variable does not establish hardware acceleration. Revert to software if visual glitches or crashes occur. Do not use install.

## Benchmark

In PowerShell from source checkout:

    powershell -NoProfile -File .\tools\benchmark-shell.ps1 -Scenario Explorer -Seconds 120
    powershell -NoProfile -File .\tools\display-diagnostics.ps1 -OutputPath "$env:TEMP\explorer-displays.json"

In extracted runtime omit tools\. Use Coexistence for preview (record renderer manually); PlasmaSoftware/PlasmaAuto only when the actual shell replacement and renderer have been validated. Wait 60 seconds after login, repeat three times, same OS, driver, hardware, power, screen mode and background tasks. Collect CSV and JSON. CPU/private bytes/working set are sampled; GPU, energy, frame-time and I/O require separate tools (WPR/WPA, GPU engine counters and PresentMon). Do not treat sum of working sets as physical RAM or compare Explorer alone against both shells combined as if it were replacement.

## Recovery

For preview, exit plasmashell then sign out and in; remaining session services are not automatically cleaned up by all inherited scripts. If work areas or data were changed, revert VM snapshot. Never kill Explorer to simulate a benchmark.

Do not use shell installation until accepted in a disposable Windows 11 VM. The fork adds a VMware guard and refuses to overwrite a legacy backup in deploy-vm and plasma-shell; existing legacy backup does not preserve original registry value absence/type and restore needs further redesign. Other historical shell switch tools are not approved. If already installed in a VM, Ctrl+Shift+Esc -> Run new task -> cmd.exe, run extracted deploy-vm.cmd restore and start explorer.exe, then sign out/in. If recovery fails use snapshot. Never install on physical host yet.
