@echo off
setlocal EnableExtensions
rem ===========================================================================
rem make-vm-package.cmd - build the VM deployment package (run on the dev box)
rem
rem Creates a zip with the CraftRoot runtime (bin, lib, plugins, qml,
rem include, share, etc. - excluding build trees, downloads and dev tools)
rem plus deploy-vm.cmd and the dbus config in the archive root, so the VM
rem only needs one file: extract plasma-vm.zip anywhere, then run the
rem deploy-vm.cmd that lands next to bin\.
rem
rem Location-independent: deploy-vm.cmd resolves the package root from its
rem own location, so no drive/path is hard-coded.
rem
rem Usage: make-vm-package.cmd [outdir]
rem   default outdir: D:\Projects\plasma-windows\vm-package
rem ===========================================================================

if not defined CRAFT_ROOT set "CRAFT_ROOT=D:\Projects\CraftRoot"
set "OUTDIR=%~1"
if "%OUTDIR%"=="" set "OUTDIR=%~dp0..\vm-package"
set "SEVENZIP=%CRAFT_ROOT%\dev-utils\bin\7za.exe"
set "PKG=%OUTDIR%\plasma-vm.zip"
set "STAGE=%OUTDIR%\stage-%RANDOM%-%RANDOM%"
set "TEMP_PKG=%OUTDIR%\plasma-vm-%RANDOM%-%RANDOM%.zip"
if not exist "%CRAFT_ROOT%\bin\plasmashell.exe" exit /b 1
if not exist "%SEVENZIP%" exit /b 1

if not exist "%OUTDIR%" mkdir "%OUTDIR%"

rem Stage the runtime contents (CraftRoot\* -> stage\ so scripts can be added).
if exist "%STAGE%" exit /b 1
if exist "%TEMP_PKG%" exit /b 1
mkdir "%STAGE%"
echo Staging runtime files (copy, this takes a while)...
robocopy "%CRAFT_ROOT%" "%STAGE%" /E /XD build download dev-utils logs doc html man tests msys include certs var /XF *.pdb /NFL /NDL /NJH /NJS /NP >nul
if errorlevel 8 (
    echo FAILED to stage files.
    exit /b 1
)

rem Drop the session scripts into the archive root next to bin\.
for %%F in (deploy-vm.cmd session-shell.cmd plasma-common.cmd plasma-shell.cmd benchmark-shell.ps1 display-diagnostics.ps1) do (
    copy /y "%~dp0%%F" "%STAGE%\" >nul
    if errorlevel 1 exit /b 1
)
copy /y "%~dp0dbus\session-plasma.conf" "%STAGE%\dbus-session-plasma.conf" >nul
if errorlevel 1 exit /b 1
copy /y "%~dp0..\LICENSE" "%STAGE%\FORK-LICENSE.txt" >nul
if errorlevel 1 exit /b 1

echo Packing zip (this takes a while)...
"%SEVENZIP%" a -tzip -mx=3 "%TEMP_PKG%" "%STAGE%\*" >nul
if errorlevel 1 (
    echo FAILED to create package.
    exit /b 1
)
"%SEVENZIP%" t "%TEMP_PKG%" >nul
if errorlevel 1 exit /b 1
move /y "%TEMP_PKG%" "%PKG%" >nul
if errorlevel 1 exit /b 1
rmdir /s /q "%STAGE%"

echo.
echo ===========================================================================
echo VM package ready:
echo   %PKG%
echo ===========================================================================
echo.
echo Next steps (VM):
echo   1. Copy plasma-vm.zip into the VM (shared folder or drag-and-drop).
echo   2. Extract it anywhere, e.g.:
echo        powershell Expand-Archive plasma-vm.zip -DestinationPath C:\plasma
echo   3. Run C:\plasma\deploy-vm.cmd
echo      (the zip contains deploy-vm.cmd + dbus-session-plasma.conf next
echo       to bin\; no other file is needed)
endlocal
