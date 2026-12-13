@echo off
setlocal
pushd "%~dp0" || exit /b 1
powershell.exe -NoLogo -NoProfile -File "%~dp0Pair-Settings.ps1" %*
set "RC=%ERRORLEVEL%"
popd
if not "%RC%"=="0" echo Test exited with code %RC%. See the message above.
pause
exit /b %RC%
