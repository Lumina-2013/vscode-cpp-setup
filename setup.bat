@echo off
chcp 65001 >nul
setlocal
title VS Code C++ Setup
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0setup-vscode-cpp.ps1" %*
set "EXITCODE=%ERRORLEVEL%"
echo.
if not "%EXITCODE%"=="0" echo Finished with exit code %EXITCODE%.
pause
endlocal
