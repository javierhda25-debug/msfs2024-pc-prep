@echo off
rem Double-click after Run-Prep.cmd: Windows updates, drivers and the game page.
rem Run it while signed in to Windows as the person who will play.
if not exist "%~dp0Install-DriversAndGame.ps1" (
  echo Install-DriversAndGame.ps1 was not found next to this file.
  echo If you opened this from inside the ZIP, close this window, right-click the ZIP,
  echo choose "Extract All", and run Run-Install.cmd from the extracted folder.
  echo.
  pause
  exit /b 1
)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Install-DriversAndGame.ps1" %*
echo.
pause
