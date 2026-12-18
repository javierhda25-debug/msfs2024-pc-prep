@echo off
rem Double-click to prepare this PC for Microsoft Flight Simulator 2024.
rem Run it while signed in to Windows as the person who will play.
if not exist "%~dp0Prepare-MSFS2024.ps1" (
  echo Prepare-MSFS2024.ps1 was not found next to this file.
  echo If you opened this from inside the ZIP, close this window, right-click the ZIP,
  echo choose "Extract All", and run Run-Prep.cmd from the extracted folder.
  echo.
  pause
  exit /b 1
)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Prepare-MSFS2024.ps1" %*
echo.
pause
