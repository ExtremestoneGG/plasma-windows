# One-command setup (experimental)

From CMD (not PowerShell):

    curl.exe -fL https://raw.githubusercontent.com/ExtremestoneGG/plasma-windows/master/tools/setup-windows.ps1 -o "%TEMP%\plasma-setup.ps1" && powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%TEMP%\plasma-setup.ps1"

Review the script first if desired. It downloads the source into D:\Projects\plasma-windows and audits the manifest. Full mode currently stops before installing the large toolchain because the source manifest and locally modified upstream Craft recipes are unresolved. That is intentional; no full desktop binary is produced.

To explicitly attempt building only the inherited Qt shell test executable (not KDE Plasma), add -ProbeOnly to the command after the .ps1 path. This installs Git, Python, VS 2022 Build Tools if missing, then Craft and Qt, and runs CMake. This path is untested on Windows. Existing tools are reused. D:\Projects\PlasmaTools is the preferred install location, D:\Projects\CraftRoot contains Craft and D:\Projects\PlasmaProbeBuild contains the probe. Installer-controlled shared files, user packages, and system files may still be written to C:. UAC or restart may be required. At least 40 GB free on D: is a conservative preflight floor, not a guarantee of sufficient space. Craft master is not pinned and may change; the test shell requires Qt >= 6.10. No shell registry changes, Explorer termination, automatic preview or desktop installation are performed.

Logs: D:\Projects\PlasmaLogs. Rerun the same command after a failure; existing sources are reused without automatic overwrite. To update a downloaded source snapshot, move the old folder aside before running again, or use git pull for a clean Git checkout. Do not delete any existing project or toolchain without checking its contents.

Full compilation remains blocked until the manifest and Craft recipes are reconstructed, pinned and verified. See windows11-build-and-test.md.
