@echo off
chcp 65001 >nul
setlocal EnableExtensions
title VS Code C++ One-Click Setup

set "PS1=%~dp0setup-vscode-cpp.ps1"
set "TARGET=%~1"

if not exist "%PS1%" (
    echo [ERROR] setup-vscode-cpp.ps1 not found next to this bat.
    echo Keep this bat in the same folder as setup-vscode-cpp.ps1.
    pause
    exit /b 1
)

if not defined TARGET (
    echo.
    echo Drag a folder onto this bat, or paste a folder path below.
    echo Current folder: %CD%
    set /p "TARGET=Folder path (Enter = current folder): "
)
if not defined TARGET set "TARGET=%CD%"

rem Remove surrounding quotes and make the path absolute
set "TARGET=%TARGET:"=%"
for %%I in ("%TARGET%") do set "TARGET=%%~fI"

if not exist "%TARGET%\" (
    echo.
    echo [ERROR] Folder not found: %TARGET%
    pause
    exit /b 1
)

echo.
echo Target folder:
echo   %TARGET%
echo.
echo Running setup (auto-confirm)...
echo.

powershell -NoProfile -ExecutionPolicy Bypass -File "%PS1%" -Workspace "%TARGET%" -Yes
set "EXITCODE=%ERRORLEVEL%"

echo.
if not "%EXITCODE%"=="0" (
    echo Setup finished with exit code %EXITCODE%. Check the messages above.
) else (
    echo Setup completed.
)
pause
exit /b %EXITCODE%
