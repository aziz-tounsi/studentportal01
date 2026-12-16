param(
    [string]$AdminAppUrl = '',
    [string]$ConsoleAppUrl = '',
    [switch]$SkipInstallOnThisPc,
    [switch]$SkipDesktopZipCopy
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.IO.Compression.FileSystem

$repoRoot = Split-Path -Parent $PSScriptRoot
$distRoot = Join-Path $repoRoot 'dist_windows'
$desktopDir = [Environment]::GetFolderPath('Desktop')
$targetsFile = Join-Path $PSScriptRoot 'vercel_targets.json'

if (Test-Path $targetsFile) {
    try {
        $savedTargets = Get-Content $targetsFile -Raw | ConvertFrom-Json
        if ([string]::IsNullOrWhiteSpace($AdminAppUrl) -and $savedTargets.admin_url) {
            $AdminAppUrl = [string]$savedTargets.admin_url
        }
        if ([string]::IsNullOrWhiteSpace($ConsoleAppUrl) -and $savedTargets.console_url) {
            $ConsoleAppUrl = [string]$savedTargets.console_url
        }
    } catch {}
}

if ([string]::IsNullOrWhiteSpace($AdminAppUrl)) { $AdminAppUrl = 'local' }
if ([string]::IsNullOrWhiteSpace($ConsoleAppUrl)) { $ConsoleAppUrl = 'local' }

$icoBuilderCode = @'
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Cryptography;

public static class MultiSizeIconBuilder {
    public static string BuildHashedIco(string pngPath, string outputDir, string prefix) {
        byte[] icoBytes;
        using (Image src = Image.FromFile(pngPath)) {
            int[] sizes = new int[] { 16, 24, 32, 48, 64, 256 };
            List<byte[]> payloads = new List<byte[]>(sizes.Length);
            List<int> widths = new List<int>(sizes.Length);

            foreach (int sz in sizes) {
                using (Bitmap bmp = new Bitmap(sz, sz, PixelFormat.Format32bppArgb)) {
                    using (Graphics g = Graphics.FromImage(bmp)) {
                        g.Clear(Color.Transparent);
                        g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                        g.SmoothingMode = SmoothingMode.HighQuality;
                        g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                        g.CompositingQuality = CompositingQuality.HighQuality;
                        g.DrawImage(src, 0, 0, sz, sz);
                    }
                    widths.Add(sz);
                    if (sz >= 256) {
                        using (MemoryStream ps = new MemoryStream()) {
                            bmp.Save(ps, ImageFormat.Png);
                            payloads.Add(ps.ToArray());
                        }
                    } else {
                        payloads.Add(EncodeDibEntry(bmp));
                    }
                }
            }

            using (MemoryStream ms = new MemoryStream())
            using (BinaryWriter bw = new BinaryWriter(ms)) {
                bw.Write((ushort)0);
                bw.Write((ushort)1);
                bw.Write((ushort)sizes.Length);

                int offset = 6 + (16 * sizes.Length);
                for (int i = 0; i < sizes.Length; i++) {
                    byte dim = widths[i] >= 256 ? (byte)0 : (byte)widths[i];
                    byte[] data = payloads[i];
                    bw.Write(dim);
                    bw.Write(dim);
                    bw.Write((byte)0);
                    bw.Write((byte)0);
                    bw.Write((ushort)1);
                    bw.Write((ushort)32);
                    bw.Write((uint)data.Length);
                    bw.Write((uint)offset);
                    offset += data.Length;
                }
                for (int i = 0; i < sizes.Length; i++) {
                    bw.Write(payloads[i]);
                }
                bw.Flush();
                icoBytes = ms.ToArray();
            }
        }

        string hash;
        using (SHA256 sha = SHA256.Create()) {
            byte[] h = sha.ComputeHash(icoBytes);
            hash = BitConverter.ToString(h, 0, 4).Replace("-", "").ToLowerInvariant();
        }
        string icoPath = Path.Combine(outputDir, prefix + "_" + hash + ".ico");
        File.WriteAllBytes(icoPath, icoBytes);
        return icoPath;
    }

    private static byte[] EncodeDibEntry(Bitmap bmp) {
        int w = bmp.Width;
        int h = bmp.Height;
        BitmapData bd = bmp.LockBits(new Rectangle(0, 0, w, h), ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
        byte[] bgra = new byte[w * h * 4];
        try {
            for (int y = 0; y < h; y++) {
                IntPtr rowPtr = new IntPtr(bd.Scan0.ToInt64() + (long)y * bd.Stride);
                int dstRow = (h - 1 - y) * w * 4;
                Marshal.Copy(rowPtr, bgra, dstRow, w * 4);
            }
        } finally {
            bmp.UnlockBits(bd);
        }

        int maskStride = ((w + 31) / 32) * 4;
        byte[] andMask = new byte[maskStride * h];
        for (int row = 0; row < h; row++) {
            for (int x = 0; x < w; x++) {
                byte alpha = bgra[(row * w + x) * 4 + 3];
                if (alpha < 128) {
                    andMask[row * maskStride + (x / 8)] |= (byte)(0x80 >> (x % 8));
                }
            }
        }

        using (MemoryStream ms = new MemoryStream())
        using (BinaryWriter bw = new BinaryWriter(ms)) {
            bw.Write((uint)40);      // biSize
            bw.Write((int)w);        // biWidth
            bw.Write((int)(h * 2));  // biHeight (color + mask)
            bw.Write((ushort)1);     // biPlanes
            bw.Write((ushort)32);    // biBitCount
            bw.Write((uint)0);       // biCompression (BI_RGB)
            bw.Write((uint)(bgra.Length + andMask.Length));
            bw.Write((int)0);
            bw.Write((int)0);
            bw.Write((uint)0);
            bw.Write((uint)0);
            bw.Write(bgra);
            bw.Write(andMask);
            bw.Flush();
            return ms.ToArray();
        }
    }
}
'@

if (-not ([System.Management.Automation.PSTypeName]'MultiSizeIconBuilder').Type) {
    Add-Type -TypeDefinition $icoBuilderCode -ReferencedAssemblies System.Drawing
}

$serverCSharp = @'
using System;
using System.Collections.Generic;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Threading;

public static class PythaOneStaticServer {
    private static readonly Dictionary<string, string> MimeTypes = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase) {
        { ".html", "text/html; charset=utf-8" },
        { ".js", "application/javascript; charset=utf-8" },
        { ".mjs", "application/javascript; charset=utf-8" },
        { ".css", "text/css; charset=utf-8" },
        { ".json", "application/json; charset=utf-8" },
        { ".wasm", "application/wasm" },
        { ".png", "image/png" },
        { ".jpg", "image/jpeg" },
        { ".jpeg", "image/jpeg" },
        { ".svg", "image/svg+xml" },
        { ".ico", "image/x-icon" },
        { ".ttf", "font/ttf" },
        { ".otf", "font/otf" },
        { ".woff", "font/woff" },
        { ".woff2", "font/woff2" },
        { ".map", "application/json; charset=utf-8" }
    };

    public static void Run(int port, string webRoot) {
        string fullRoot = Path.GetFullPath(webRoot);
        string fullRootPrefix = fullRoot.TrimEnd(Path.DirectorySeparatorChar) + Path.DirectorySeparatorChar;
        TcpListener listener = new TcpListener(IPAddress.Loopback, port);
        listener.Start();
        try {
            while (true) {
                TcpClient client = listener.AcceptTcpClient();
                ThreadPool.QueueUserWorkItem(delegate(object state) {
                    HandleClient((TcpClient)state, fullRoot, fullRootPrefix);
                }, client);
            }
        } finally {
            listener.Stop();
        }
    }

    private static void HandleClient(TcpClient client, string fullRoot, string fullRootPrefix) {
        try {
            client.ReceiveTimeout = 5000;
            client.SendTimeout = 15000;
            using (NetworkStream stream = client.GetStream())
            using (StreamReader reader = new StreamReader(stream, Encoding.ASCII, false, 4096, true)) {
                string requestLine = reader.ReadLine();
                if (string.IsNullOrWhiteSpace(requestLine)) return;
                while (true) {
                    string hdr = reader.ReadLine();
                    if (string.IsNullOrEmpty(hdr)) break;
                }

                string[] parts = requestLine.Split(' ');
                string method = parts.Length >= 1 ? parts[0].ToUpperInvariant() : "GET";
                string rawTarget = parts.Length >= 2 ? parts[1] : "/";
                int qIdx = rawTarget.IndexOf('?');
                string pathPart = qIdx >= 0 ? rawTarget.Substring(0, qIdx) : rawTarget;
                string pathOnly = Uri.UnescapeDataString(pathPart).TrimStart('/');
                if (string.IsNullOrEmpty(pathOnly)) pathOnly = "index.html";

                string safeRel = pathOnly.Replace('/', Path.DirectorySeparatorChar);
                string candidate = Path.GetFullPath(Path.Combine(fullRoot, safeRel));

                string statusLine;
                byte[] body;
                string contentType;
                string cacheHeader;

                bool insideRoot = candidate.Equals(fullRoot, StringComparison.OrdinalIgnoreCase)
                    || candidate.StartsWith(fullRootPrefix, StringComparison.OrdinalIgnoreCase);

                if (!insideRoot) {
                    statusLine = "HTTP/1.1 403 Forbidden";
                    body = Encoding.UTF8.GetBytes("Forbidden");
                    contentType = "text/plain; charset=utf-8";
                    cacheHeader = "no-store";
                } else {
                    if (!File.Exists(candidate)) {
                        candidate = Path.Combine(fullRoot, "index.html");
                        contentType = "text/html; charset=utf-8";
                        cacheHeader = "no-cache, no-store, must-revalidate";
                    } else {
                        string ext = Path.GetExtension(candidate);
                        if (!MimeTypes.TryGetValue(ext, out contentType)) {
                            contentType = "application/octet-stream";
                        }
                        bool isImmutableAsset =
                            ext.Equals(".wasm", StringComparison.OrdinalIgnoreCase) ||
                            ext.Equals(".ttf", StringComparison.OrdinalIgnoreCase) ||
                            ext.Equals(".otf", StringComparison.OrdinalIgnoreCase) ||
                            ext.Equals(".woff", StringComparison.OrdinalIgnoreCase) ||
                            ext.Equals(".woff2", StringComparison.OrdinalIgnoreCase) ||
                            ext.Equals(".png", StringComparison.OrdinalIgnoreCase) ||
                            ext.Equals(".jpg", StringComparison.OrdinalIgnoreCase) ||
                            ext.Equals(".jpeg", StringComparison.OrdinalIgnoreCase) ||
                            ext.Equals(".svg", StringComparison.OrdinalIgnoreCase) ||
                            ext.Equals(".ico", StringComparison.OrdinalIgnoreCase) ||
                            safeRel.StartsWith("canvaskit" + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase);
                        cacheHeader = isImmutableAsset
                            ? "public, max-age=86400"
                            : "no-cache, no-store, must-revalidate";
                    }
                    statusLine = "HTTP/1.1 200 OK";
                    body = File.ReadAllBytes(candidate);
                }

                string headers = statusLine + "\r\nContent-Type: " + contentType
                    + "\r\nContent-Length: " + body.Length
                    + "\r\nCache-Control: " + cacheHeader
                    + "\r\nAccess-Control-Allow-Origin: *\r\nConnection: close\r\n\r\n";
                byte[] headerBytes = Encoding.ASCII.GetBytes(headers);
                stream.Write(headerBytes, 0, headerBytes.Length);
                if (method != "HEAD" && body.Length > 0) {
                    stream.Write(body, 0, body.Length);
                }
                stream.Flush();
            }
        } catch {
        } finally {
            try { client.Close(); } catch {}
        }
    }
}
'@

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

$serverCode = '__SERVER_CODE__'

if (-not ([System.Management.Automation.PSTypeName]'PythaOneStaticServer').Type) {
    Add-Type -TypeDefinition $serverCode -Language CSharp
}

[PythaOneStaticServer]::Run($Port, $WebRoot)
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
  "  $s = $ws.CreateShortcut((Join-Path $dir '__DISPLAY_NAME__.lnk')); " ^
  "  $s.TargetPath = 'wscript.exe'; " ^
  "  $q = [char]34; $s.Arguments = $q + (Join-Path $dest 'launch.vbs') + $q; " ^
  "  $s.WorkingDirectory = $dest; " ^
  "  $s.IconLocation = (Join-Path $dest '__ICON_FILE__') + ',0'; " ^
  "  $s.Description = '__DESCRIPTION__'; " ^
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
echo __DISPLAY_NAME__ installed successfully!
echo Shortcuts added to Desktop and Start Menu ^> Talim.
'@

$uninstallBatTemplate = @'
@echo off
setlocal
set "DEST=%LOCALAPPDATA%\PythaOne\__APP_FOLDER__"
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command ^
  "$dest = $env:DEST; " ^
  "Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -like ('*' + $dest + '*') } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }; " ^
  "$desktopLnk = Join-Path ([Environment]::GetFolderPath('Desktop')) '__DISPLAY_NAME__.lnk'; " ^
  "$startLnk = Join-Path ([Environment]::GetFolderPath('Programs')) 'Talim\__DISPLAY_NAME__.lnk'; " ^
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

Configured Launch Target (app_url.txt): __APP_URL__
- When set to an https:// URL, this desktop app automatically loads live updates without reinstalling.
- To switch back to offline-bundled assets on http://127.0.0.1:__PORT__, set app_url.txt inside
  %LOCALAPPDATA%\PythaOne\__APP_FOLDER__\app_url.txt to: local
'@

$apps = @(
    @{
        Key         = 'admin_dashboard'
        PackageDir  = 'Talim_Admin_Dashboard_Setup'
        ZipName     = 'Talim_Admin_Dashboard_Windows.zip'
        AppFolder   = 'AdminDashboard'
        DisplayName = 'Talim'
        Description = 'Talim - Administration Dashboard'
        InstallBat  = 'Install_Talim_Admin.bat'
        UninstallBat= 'Uninstall_Talim_Admin.bat'
        Port        = '58411'
        AppUrl      = $AdminAppUrl
        BuildWeb    = Join-Path $repoRoot 'admin_dashboard\build\web'
        IconPng     = Join-Path $repoRoot 'admin_dashboard\web\icons\Icon-512.png'
    },
    @{
        Key         = 'platform_console'
        PackageDir  = 'Taalim_Console_Dashboard_Setup'
        ZipName     = 'Taalim_Console_Dashboard_Windows.zip'
        AppFolder   = 'SaaSConsole'
        DisplayName = 'Taalim Console Dashboard'
        Description = 'Taalim Console Dashboard - Super Admin SaaS'
        InstallBat  = 'Install_Taalim_Console.bat'
        UninstallBat= 'Uninstall_Taalim_Console.bat'
        Port        = '58412'
        AppUrl      = $ConsoleAppUrl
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
    $vercelMeta = Join-Path $webDest '.vercel'
    if (Test-Path $vercelMeta) { Remove-Item $vercelMeta -Recurse -Force }

    $icoPath = [MultiSizeIconBuilder]::BuildHashedIco($app.IconPng, $pkgDir, 'app')
    $icoFileName = [System.IO.Path]::GetFileName($icoPath)

    $tokens = @{
        '__PORT__'         = $app.Port
        '__APP_FOLDER__'   = $app.AppFolder
        '__DISPLAY_NAME__' = $app.DisplayName
        '__DESCRIPTION__'  = $app.Description
        '__INSTALL_BAT__'  = $app.InstallBat
        '__APP_URL__'      = $app.AppUrl
        '__ICON_FILE__'    = $icoFileName
        '__SERVER_CODE__'  = $serverCSharp.Replace("'", "''")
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
    [System.IO.File]::WriteAllText((Join-Path $pkgDir 'app_url.txt'), $app.AppUrl, [System.Text.Encoding]::ASCII)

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
        $destInstallDir = Join-Path $env:LOCALAPPDATA "PythaOne\$($app.AppFolder)"
        Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -like "*$destInstallDir*" } | ForEach-Object {
            Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue
        }
        Start-Process -FilePath 'cmd.exe' -ArgumentList '/c', "`"$(Join-Path $pkgDir $app.InstallBat)`"" -Wait -NoNewWindow
        Write-Output "Installed $($app.DisplayName) to $destInstallDir (icon: $icoFileName)"
    }
}

if (-not $SkipInstallOnThisPc) {
    $shellNotifySig = '[DllImport("shell32.dll")] public static extern void SHChangeNotify(int wEventId, int uFlags, IntPtr dwItem1, IntPtr dwItem2);'
    $shellNotifyType = Add-Type -MemberDefinition $shellNotifySig -Name 'Win32ShellNotify' -Namespace 'Win32' -PassThru -ErrorAction SilentlyContinue
    if ($shellNotifyType) {
        $shellNotifyType::SHChangeNotify(0x08000000, 0x0000, [IntPtr]::Zero, [IntPtr]::Zero)
    }
}
