param(
    [switch]$SkipInstallOnThisPc,
    [switch]$SkipDesktopZipCopy
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.IO.Compression.FileSystem

$repoRoot = Split-Path -Parent $PSScriptRoot
$distRoot = Join-Path $repoRoot 'dist_windows'
$desktopDir = [Environment]::GetFolderPath('Desktop')

function Convert-PngToIco {
    param(
        [string]$PngPath,
        [string]$IcoPath
    )
    $src = [System.Drawing.Image]::FromFile($PngPath)
    try {
        $size = 256
        $bmp = New-Object System.Drawing.Bitmap($size, $size)
        try {
            $g = [System.Drawing.Graphics]::FromImage($bmp)
            try {
                $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
                $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
                $g.DrawImage($src, 0, 0, $size, $size)
            } finally {
                $g.Dispose()
            }
            $pngStream = New-Object System.IO.MemoryStream
            try {
                $bmp.Save($pngStream, [System.Drawing.Imaging.ImageFormat]::Png)
                $pngBytes = $pngStream.ToArray()
            } finally {
                $pngStream.Dispose()
            }
        } finally {
            $bmp.Dispose()
        }
    } finally {
        $src.Dispose()
    }

    $fs = [System.IO.File]::Create($IcoPath)
    $bw = New-Object System.IO.BinaryWriter($fs)
    try {
        # ICONDIR (6 bytes): reserved=0, type=1 (icon), count=1
        $bw.Write([UInt16]0)
        $bw.Write([UInt16]1)
        $bw.Write([UInt16]1)
        # ICONDIRENTRY (16 bytes): 0 means 256px
        $bw.Write([Byte]0)
        $bw.Write([Byte]0)
        $bw.Write([Byte]0)
        $bw.Write([Byte]0)
        $bw.Write([UInt16]1)
        $bw.Write([UInt16]32)
        $bw.Write([UInt32]$pngBytes.Length)
        $bw.Write([UInt32]22)
        $bw.Write($pngBytes)
    } finally {
        $bw.Dispose()
        $fs.Dispose()
    }
}

$serverTemplate = @'
param(
    [int]$Port = __PORT__,
    [string]$WebRoot = (Join-Path $PSScriptRoot 'web')
)

$ErrorActionPreference = 'Stop'

# Exit cleanly if another instance is already serving this port
$probe = New-Object System.Net.Sockets.TcpClient
try {
    $iar = $probe.BeginConnect('127.0.0.1', $Port, $null, $null)
    if ($iar.AsyncWaitHandle.WaitOne(250, $false) -and $probe.Connected) {
        $probe.Close()
        exit 0
    }
} catch {}
finally {
    $probe.Dispose()
}

$mimeTypes = @{
    '.html' = 'text/html; charset=utf-8'
    '.js'   = 'application/javascript; charset=utf-8'
    '.mjs'  = 'application/javascript; charset=utf-8'
    '.css'  = 'text/css; charset=utf-8'
    '.json' = 'application/json; charset=utf-8'
    '.wasm' = 'application/wasm'
    '.png'  = 'image/png'
    '.jpg'  = 'image/jpeg'
    '.jpeg' = 'image/jpeg'
    '.svg'  = 'image/svg+xml'
    '.ico'  = 'image/x-icon'
    '.ttf'  = 'font/ttf'
    '.otf'  = 'font/otf'
    '.woff' = 'font/woff'
    '.woff2'= 'font/woff2'
    '.map'  = 'application/json; charset=utf-8'
}

$listener = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, $Port)
$listener.Start()

try {
    while ($true) {
        $client = $listener.AcceptTcpClient()
        try {
            $client.ReceiveTimeout = 5000
            $client.SendTimeout = 15000
            $stream = $client.GetStream()
            $reader = New-Object System.IO.StreamReader($stream, [System.Text.Encoding]::ASCII, $false, 4096, $true)
            $requestLine = $reader.ReadLine()
            if ([string]::IsNullOrWhiteSpace($requestLine)) {
                $client.Close()
                continue
            }
            while ($true) {
                $hdr = $reader.ReadLine()
                if ([string]::IsNullOrEmpty($hdr)) { break }
            }

            $parts = $requestLine.Split(' ')
            $method = if ($parts.Length -ge 1) { $parts[0].ToUpperInvariant() } else { 'GET' }
            $rawTarget = if ($parts.Length -ge 2) { $parts[1] } else { '/' }
            $pathOnly = ($rawTarget.Split('?')[0])
            $pathOnly = [System.Uri]::UnescapeDataString($pathOnly).TrimStart('/')
            if ([string]::IsNullOrEmpty($pathOnly)) { $pathOnly = 'index.html' }

            $safeRel = $pathOnly.Replace('/', [System.IO.Path]::DirectorySeparatorChar)
            $fullWebRoot = [System.IO.Path]::GetFullPath($WebRoot)
            $fullWebRootPrefix = $fullWebRoot.TrimEnd([System.IO.Path]::DirectorySeparatorChar) + [System.IO.Path]::DirectorySeparatorChar
            $candidate = [System.IO.Path]::GetFullPath((Join-Path $fullWebRoot $safeRel))

            if (-not ($candidate.Equals($fullWebRoot, [System.StringComparison]::OrdinalIgnoreCase) -or $candidate.StartsWith($fullWebRootPrefix, [System.StringComparison]::OrdinalIgnoreCase))) {
                $statusLine = "HTTP/1.1 403 Forbidden"
                $body = [System.Text.Encoding]::UTF8.GetBytes("Forbidden")
                $contentType = "text/plain; charset=utf-8"
                $cacheHeader = "no-store"
            } elseif (-not (Test-Path -LiteralPath $candidate -PathType Leaf)) {
                $candidate = Join-Path $fullWebRoot 'index.html'
                $statusLine = "HTTP/1.1 200 OK"
                $body = [System.IO.File]::ReadAllBytes($candidate)
                $contentType = "text/html; charset=utf-8"
                $cacheHeader = "no-cache, no-store, must-revalidate"
            } else {
                $statusLine = "HTTP/1.1 200 OK"
                $body = [System.IO.File]::ReadAllBytes($candidate)
                $ext = [System.IO.Path]::GetExtension($candidate).ToLowerInvariant()
                $contentType = if ($mimeTypes.ContainsKey($ext)) { $mimeTypes[$ext] } else { 'application/octet-stream' }
                $leafName = [System.IO.Path]::GetFileName($candidate).ToLowerInvariant()
                $cacheHeader = if ($leafName -in @('index.html', 'version.json', 'flutter_bootstrap.js', 'sw.js', 'manifest.json')) {
                    "no-cache, no-store, must-revalidate"
                } else {
                    "public, max-age=3600"
                }
            }

            if ($method -eq 'HEAD') { $sendBody = @() } else { $sendBody = $body }

            $headersText = "$statusLine`r`nContent-Type: $contentType`r`nContent-Length: $($body.Length)`r`nCache-Control: $cacheHeader`r`nAccess-Control-Allow-Origin: *`r`nConnection: close`r`n`r`n"
            $headerBytes = [System.Text.Encoding]::ASCII.GetBytes($headersText)
            $stream.Write($headerBytes, 0, $headerBytes.Length)
            if ($sendBody.Length -gt 0) {
                $stream.Write($sendBody, 0, $sendBody.Length)
            }
            $stream.Flush()
        } catch {}
        finally {
            try { $client.Close() } catch {}
        }
    }
} finally {
    $listener.Stop()
}
'@

$launchVbsTemplate = @'
Set fso = CreateObject("Scripting.FileSystemObject")
Set shell = CreateObject("WScript.Shell")
appDir = fso.GetParentFolderName(WScript.ScriptFullName)
urlFile = appDir & "\app_url.txt"
targetUrl = "http://127.0.0.1:__PORT__"

If fso.FileExists(urlFile) Then
  Set tf = fso.OpenTextFile(urlFile, 1)
  If Not tf.AtEndOfStream Then
    customUrl = Trim(tf.ReadLine())
    If Left(LCase(customUrl), 4) = "http" Then
      targetUrl = customUrl
    End If
  End If
  tf.Close
End If

If Left(LCase(targetUrl), 16) = "http://127.0.0.1" Then
  psCmd = "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File """ & appDir & "\server.ps1"" -Port __PORT__"
  shell.Run psCmd, 0, False
  On Error Resume Next
  Set http = CreateObject("WinHttp.WinHttpRequest.5.1")
  For i = 1 To 25
    WScript.Sleep 150
    Err.Clear
    http.Open "GET", "http://127.0.0.1:__PORT__/version.json", False
    http.SetTimeouts 200, 200, 200, 200
    http.Send
    If Err.Number = 0 And http.Status = 200 Then Exit For
  Next
  On Error GoTo 0
End If

profileDir = shell.ExpandEnvironmentStrings("%LOCALAPPDATA%") & "\PythaOne\__APP_FOLDER__\profile"
If Not fso.FolderExists(shell.ExpandEnvironmentStrings("%LOCALAPPDATA%") & "\PythaOne") Then
  fso.CreateFolder(shell.ExpandEnvironmentStrings("%LOCALAPPDATA%") & "\PythaOne")
End If
If Not fso.FolderExists(shell.ExpandEnvironmentStrings("%LOCALAPPDATA%") & "\PythaOne\__APP_FOLDER__") Then
  fso.CreateFolder(shell.ExpandEnvironmentStrings("%LOCALAPPDATA%") & "\PythaOne\__APP_FOLDER__")
End If

chrome1 = shell.ExpandEnvironmentStrings("%ProgramFiles%") & "\Google\Chrome\Application\chrome.exe"
chrome2 = shell.ExpandEnvironmentStrings("%ProgramFiles(x86)%") & "\Google\Chrome\Application\chrome.exe"
chrome3 = shell.ExpandEnvironmentStrings("%LocalAppData%") & "\Google\Chrome\Application\chrome.exe"
edge1 = shell.ExpandEnvironmentStrings("%ProgramFiles(x86)%") & "\Microsoft\Edge\Application\msedge.exe"
edge2 = shell.ExpandEnvironmentStrings("%ProgramFiles%") & "\Microsoft\Edge\Application\msedge.exe"

browserExe = ""
If fso.FileExists(chrome1) Then
  browserExe = chrome1
ElseIf fso.FileExists(chrome2) Then
  browserExe = chrome2
ElseIf fso.FileExists(chrome3) Then
  browserExe = chrome3
ElseIf fso.FileExists(edge1) Then
  browserExe = edge1
ElseIf fso.FileExists(edge2) Then
  browserExe = edge2
End If

If browserExe = "" Then
  shell.Run targetUrl, 1, False
Else
  cmd = """" & browserExe & """ --app=""" & targetUrl & """ --user-data-dir=""" & profileDir & """ --no-first-run --no-default-browser-check"
  shell.Run cmd, 1, False
End If
'@

$installBatTemplate = @'
@echo off
setlocal
set "SRC=%~dp0"
set "DEST=%LOCALAPPDATA%\PythaOne\__APP_FOLDER__"

echo Installing __DISPLAY_NAME__...
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command ^
  "$src = $env:SRC.TrimEnd('\'); $dest = $env:DEST; " ^
  "if (-not (Test-Path $dest)) { New-Item -ItemType Directory -Path $dest -Force | Out-Null }; " ^
  "Copy-Item -Path (Join-Path $src '*') -Destination $dest -Recurse -Force -Exclude 'Install_*.bat'; " ^
  "$ws = New-Object -ComObject WScript.Shell; " ^
  "$desktop = [Environment]::GetFolderPath('Desktop'); " ^
  "$startMenu = Join-Path ([Environment]::GetFolderPath('Programs')) 'PythaOne'; " ^
  "if (-not (Test-Path $startMenu)) { New-Item -ItemType Directory -Path $startMenu -Force | Out-Null }; " ^
  "foreach ($dir in @($desktop, $startMenu)) { " ^
  "  $s = $ws.CreateShortcut((Join-Path $dir '__DISPLAY_NAME__.lnk')); " ^
  "  $s.TargetPath = 'wscript.exe'; " ^
  "  $q = [char]34; $s.Arguments = $q + (Join-Path $dest 'launch.vbs') + $q; " ^
  "  $s.WorkingDirectory = $dest; " ^
  "  $s.IconLocation = (Join-Path $dest 'app.ico') + ',0'; " ^
  "  $s.Description = '__DESCRIPTION__'; " ^
  "  $s.Save(); " ^
  "}"

if errorlevel 1 (
  echo Installation failed.
  pause
  exit /b 1
)

echo.
echo __DISPLAY_NAME__ installed successfully!
echo Shortcuts added to Desktop and Start Menu ^> PythaOne.
'@

$uninstallBatTemplate = @'
@echo off
setlocal
set "DEST=%LOCALAPPDATA%\PythaOne\__APP_FOLDER__"
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command ^
  "$dest = $env:DEST; " ^
  "Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -like ('*' + $dest + '*') } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }; " ^
  "$desktopLnk = Join-Path ([Environment]::GetFolderPath('Desktop')) '__DISPLAY_NAME__.lnk'; " ^
  "$startLnk = Join-Path ([Environment]::GetFolderPath('Programs')) 'PythaOne\__DISPLAY_NAME__.lnk'; " ^
  "Remove-Item $desktopLnk, $startLnk -Force -ErrorAction SilentlyContinue; " ^
  "if (Test-Path $dest) { Remove-Item $dest -Recurse -Force -ErrorAction SilentlyContinue }"
echo __DISPLAY_NAME__ uninstalled.
'@

$readmeTemplate = @'
__DISPLAY_NAME__ - Windows Desktop Package
=============================================

How to install on ANY Windows 10 / Windows 11 PC:
1. Extract this ZIP folder anywhere.
2. Double-click: __INSTALL_BAT__
3. Launch "__DISPLAY_NAME__" from your Desktop or Start Menu.

Remote HTTPS Auto-Update Mode (optional):
- By default this package launches offline-bundled web assets locally on http://127.0.0.1:__PORT__.
- Once deployed to an HTTPS URL (Vercel / Cloudflare Pages / Netlify), put that URL in app_url.txt
  inside %LOCALAPPDATA%\PythaOne\__APP_FOLDER__\app_url.txt (or here before running Install) to
  automatically receive live builds without reinstalling.
'@

$apps = @(
    @{
        Key         = 'admin_dashboard'
        PackageDir  = 'PythaOne_Admin_Dashboard_Setup'
        ZipName     = 'PythaOne_Admin_Dashboard_Windows.zip'
        AppFolder   = 'AdminDashboard'
        DisplayName = 'PythaOne Admin Dashboard'
        Description = 'PythaOne School Administration Dashboard'
        InstallBat  = 'Install_PythaOne_Admin.bat'
        UninstallBat= 'Uninstall_PythaOne_Admin.bat'
        Port        = '58411'
        BuildWeb    = Join-Path $repoRoot 'admin_dashboard\build\web'
        IconPng     = Join-Path $repoRoot 'admin_dashboard\web\icons\Icon-512.png'
    },
    @{
        Key         = 'platform_console'
        PackageDir  = 'PythaOne_SaaS_Console_Setup'
        ZipName     = 'PythaOne_SaaS_Console_Windows.zip'
        AppFolder   = 'SaaSConsole'
        DisplayName = 'PythaOne SaaS Console'
        Description = 'PythaOne Super Admin SaaS Console'
        InstallBat  = 'Install_PythaOne_Console.bat'
        UninstallBat= 'Uninstall_PythaOne_Console.bat'
        Port        = '58412'
        BuildWeb    = Join-Path $repoRoot 'platform_console\build\web'
        IconPng     = Join-Path $repoRoot 'platform_console\web\icons\Icon-512.png'
    }
)

if (-not (Test-Path $distRoot)) {
    New-Item -ItemType Directory -Path $distRoot -Force | Out-Null
}

foreach ($app in $apps) {
    if (-not (Test-Path $app.BuildWeb)) {
        throw "Missing build/web folder for $($app.Key): $($app.BuildWeb)"
    }

    $pkgDir = Join-Path $distRoot $app.PackageDir
    if (Test-Path $pkgDir) { Remove-Item $pkgDir -Recurse -Force }
    New-Item -ItemType Directory -Path $pkgDir -Force | Out-Null

    $webDest = Join-Path $pkgDir 'web'
    Copy-Item -Path $app.BuildWeb -Destination $webDest -Recurse -Force

    Convert-PngToIco -PngPath $app.IconPng -IcoPath (Join-Path $pkgDir 'app.ico')

    $tokens = @{
        '__PORT__'         = $app.Port
        '__APP_FOLDER__'   = $app.AppFolder
        '__DISPLAY_NAME__' = $app.DisplayName
        '__DESCRIPTION__'  = $app.Description
        '__INSTALL_BAT__'  = $app.InstallBat
    }

    function Apply-Tokens([string]$text) {
        $res = $text
        foreach ($k in $tokens.Keys) { $res = $res.Replace($k, $tokens[$k]) }
        return $res
    }

    [System.IO.File]::WriteAllText((Join-Path $pkgDir 'server.ps1'), (Apply-Tokens $serverTemplate), [System.Text.Encoding]::UTF8)
    [System.IO.File]::WriteAllText((Join-Path $pkgDir 'launch.vbs'), (Apply-Tokens $launchVbsTemplate), [System.Text.Encoding]::ASCII)
    [System.IO.File]::WriteAllText((Join-Path $pkgDir $app.InstallBat), (Apply-Tokens $installBatTemplate), [System.Text.Encoding]::ASCII)
    [System.IO.File]::WriteAllText((Join-Path $pkgDir $app.UninstallBat), (Apply-Tokens $uninstallBatTemplate), [System.Text.Encoding]::ASCII)
    [System.IO.File]::WriteAllText((Join-Path $pkgDir 'README.txt'), (Apply-Tokens $readmeTemplate), [System.Text.Encoding]::UTF8)
    [System.IO.File]::WriteAllText((Join-Path $pkgDir 'app_url.txt'), 'local', [System.Text.Encoding]::ASCII)

    $zipPath = Join-Path $distRoot $app.ZipName
    if (Test-Path $zipPath) { Remove-Item $zipPath -Force }
    [System.IO.Compression.ZipFile]::CreateFromDirectory($pkgDir, $zipPath)
    Write-Output "Created package ZIP: $zipPath"

    if (-not $SkipDesktopZipCopy -and (Test-Path $desktopDir)) {
        $desktopZip = Join-Path $desktopDir $app.ZipName
        Copy-Item -Path $zipPath -Destination $desktopZip -Force
        Write-Output "Copied portable ZIP to Desktop: $desktopZip"
    }

    if (-not $SkipInstallOnThisPc) {
        # Stop any previously running local server for this app before copying
        $destInstallDir = Join-Path $env:LOCALAPPDATA "PythaOne\$($app.AppFolder)"
        Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -like "*$destInstallDir*" } | ForEach-Object {
            Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue
        }
        Start-Process -FilePath 'cmd.exe' -ArgumentList '/c', "`"$(Join-Path $pkgDir $app.InstallBat)`"" -Wait -NoNewWindow
        Write-Output "Installed $($app.DisplayName) to $destInstallDir"
    }
}
