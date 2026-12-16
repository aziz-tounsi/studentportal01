@echo off
setlocal
set "DEST=%LOCALAPPDATA%\PythaOne\SaaSConsole"
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command ^
  "$dest = $env:DEST; " ^
  "Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -like ('*' + $dest + '*') } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }; " ^
  "$desktopLnk = Join-Path ([Environment]::GetFolderPath('Desktop')) 'Taalim Console Dashboard.lnk'; " ^
  "$startLnk = Join-Path ([Environment]::GetFolderPath('Programs')) 'Talim\Taalim Console Dashboard.lnk'; " ^
  "Remove-Item $desktopLnk, $startLnk -Force -ErrorAction SilentlyContinue; " ^
  "if (Test-Path $dest) { Remove-Item $dest -Recurse -Force -ErrorAction SilentlyContinue }"
echo Taalim Console Dashboard uninstalled.