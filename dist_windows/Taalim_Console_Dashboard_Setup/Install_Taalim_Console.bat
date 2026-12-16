@echo off
setlocal
set "SRC=%~dp0"
set "DEST=%LOCALAPPDATA%\PythaOne\SaaSConsole"

echo Installing Taalim Console Dashboard...
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command ^
  "$src = $env:SRC.TrimEnd('\'); $dest = $env:DEST; " ^
  "Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -like ('*' + $dest + '*') } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }; " ^
  "if (-not (Test-Path $dest)) { New-Item -ItemType Directory -Path $dest -Force | Out-Null }; " ^
  "Remove-Item (Join-Path $dest 'web') -Recurse -Force -ErrorAction SilentlyContinue; " ^
  "Remove-Item (Join-Path $dest 'app*.ico'), (Join-Path $dest 'Uninstall_PythaOne_*.bat') -Force -ErrorAction SilentlyContinue; " ^
  "foreach ($c in @('Default\Cache', 'Default\Code Cache', 'Default\GPUCache', 'Default\Service Worker', 'Default\Favicons', 'Default\Favicons-journal')) { Remove-Item (Join-Path (Join-Path $dest 'profile') $c) -Recurse -Force -ErrorAction SilentlyContinue }; " ^
  "Copy-Item -Path (Join-Path $src '*') -Destination $dest -Recurse -Force -Exclude 'Install_*.bat'; " ^
  "$ws = New-Object -ComObject WScript.Shell; " ^
  "$desktop = [Environment]::GetFolderPath('Desktop'); " ^
  "$startMenu = Join-Path ([Environment]::GetFolderPath('Programs')) 'Talim'; " ^
  "if (-not (Test-Path $startMenu)) { New-Item -ItemType Directory -Path $startMenu -Force | Out-Null }; " ^
  "$oldStartMenu = Join-Path ([Environment]::GetFolderPath('Programs')) 'PythaOne'; " ^
  "Remove-Item (Join-Path $desktop 'PythaOne Admin Dashboard.lnk'), (Join-Path $desktop 'PythaOne SaaS Console.lnk'), (Join-Path $oldStartMenu 'PythaOne Admin Dashboard.lnk'), (Join-Path $oldStartMenu 'PythaOne SaaS Console.lnk') -Force -ErrorAction SilentlyContinue; " ^
  "foreach ($dir in @($desktop, $startMenu)) { " ^
  "  $s = $ws.CreateShortcut((Join-Path $dir 'Taalim Console Dashboard.lnk')); " ^
  "  $s.TargetPath = 'wscript.exe'; " ^
  "  $q = [char]34; $s.Arguments = $q + (Join-Path $dest 'launch.vbs') + $q; " ^
  "  $s.WorkingDirectory = $dest; " ^
  "  $s.IconLocation = (Join-Path $dest 'app_4193635b.ico') + ',0'; " ^
  "  $s.Description = 'Taalim Console Dashboard - Super Admin SaaS'; " ^
  "  $s.Save(); " ^
  "}"

if errorlevel 1 (
  echo Installation failed.
  pause
  exit /b 1
)

if exist "%SystemRoot%\System32\ie4uinit.exe" (
  "%SystemRoot%\System32\ie4uinit.exe" -show >nul 2>&1
)

echo.
echo Taalim Console Dashboard installed successfully!
echo Shortcuts added to Desktop and Start Menu ^> Talim.