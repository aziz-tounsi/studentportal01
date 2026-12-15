@echo off
setlocal
set "SRC=%~dp0"
set "DEST=%LOCALAPPDATA%\PythaOne\AdminDashboard"

echo Installing PythaOne Admin Dashboard...
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command ^
  "$src = $env:SRC.TrimEnd('\'); $dest = $env:DEST; " ^
  "if (-not (Test-Path $dest)) { New-Item -ItemType Directory -Path $dest -Force | Out-Null }; " ^
  "Copy-Item -Path (Join-Path $src '*') -Destination $dest -Recurse -Force -Exclude 'Install_*.bat'; " ^
  "$ws = New-Object -ComObject WScript.Shell; " ^
  "$desktop = [Environment]::GetFolderPath('Desktop'); " ^
  "$startMenu = Join-Path ([Environment]::GetFolderPath('Programs')) 'PythaOne'; " ^
  "if (-not (Test-Path $startMenu)) { New-Item -ItemType Directory -Path $startMenu -Force | Out-Null }; " ^
  "foreach ($dir in @($desktop, $startMenu)) { " ^
  "  $s = $ws.CreateShortcut((Join-Path $dir 'PythaOne Admin Dashboard.lnk')); " ^
  "  $s.TargetPath = 'wscript.exe'; " ^
  "  $q = [char]34; $s.Arguments = $q + (Join-Path $dest 'launch.vbs') + $q; " ^
  "  $s.WorkingDirectory = $dest; " ^
  "  $s.IconLocation = (Join-Path $dest 'app.ico') + ',0'; " ^
  "  $s.Description = 'PythaOne School Administration Dashboard'; " ^
  "  $s.Save(); " ^
  "}"

if errorlevel 1 (
  echo Installation failed.
  pause
  exit /b 1
)

echo.
echo PythaOne Admin Dashboard installed successfully!
echo Shortcuts added to Desktop and Start Menu ^> PythaOne.