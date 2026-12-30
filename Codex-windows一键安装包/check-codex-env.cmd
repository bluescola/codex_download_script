@echo off
setlocal
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0check-codex-env.ps1" %*
set "EXIT_CODE=%ERRORLEVEL%"
if "%~1"=="" (
  echo.
  echo [INFO] Exit code: %EXIT_CODE%
  echo Press any key to close this window...
  pause >nul
)
exit /b %EXIT_CODE%
