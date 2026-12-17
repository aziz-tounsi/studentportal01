param(
    [string]$AdminAppUrl = '',
    [string]$ConsoleAppUrl = '',
    [string]$CodeSignPfxPath = $env:CODESIGN_PFX_PATH,
    [string]$CodeSignPassword = $env:CODESIGN_PFX_PASSWORD,
    [string]$CodeSignThumbprint = $env:CODESIGN_THUMBPRINT,
    [string]$TimestampServer = 'http://timestamp.digicert.com',
    [switch]$SkipInstallOnThisPc,
    [switch]$SkipDesktopCopy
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

function Get-CodeSigningCertificate {
    if (-not [string]::IsNullOrWhiteSpace($CodeSignPfxPath)) {
        if (-not (Test-Path $CodeSignPfxPath)) {
            throw "Code signing PFX not found: $CodeSignPfxPath"
        }
        if ([string]::IsNullOrEmpty($CodeSignPassword)) {
            return New-Object System.Security.Cryptography.X509Certificates.X509Certificate2($CodeSignPfxPath)
        }
        return New-Object System.Security.Cryptography.X509Certificates.X509Certificate2(
            $CodeSignPfxPath,
            $CodeSignPassword
        )
    }

    if (-not [string]::IsNullOrWhiteSpace($CodeSignThumbprint)) {
        $cleanThumb = ($CodeSignThumbprint -replace '\s+', '').ToUpperInvariant()
        foreach ($storeLoc in @('CurrentUser', 'LocalMachine')) {
            $match = Get-ChildItem "Cert:\$storeLoc\My" -ErrorAction SilentlyContinue |
                Where-Object { $_.Thumbprint -eq $cleanThumb -and $_.HasPrivateKey } |
                Select-Object -First 1
            if ($match) { return $match }
        }
        throw "Code signing certificate not found in My store: $cleanThumb"
    }

    return $null
}

$signingCert = Get-CodeSigningCertificate

function Invoke-AuthenticodeSign {
    param([string]$FilePath)
    if ($null -eq $signingCert -or -not (Test-Path $FilePath)) { return }
    $params = @{
        FilePath      = $FilePath
        Certificate   = $signingCert
        HashAlgorithm = 'SHA256'
    }
    if (-not [string]::IsNullOrWhiteSpace($TimestampServer)) {
        $params.TimestampServer = $TimestampServer
    }
    $sig = Set-AuthenticodeSignature @params
    if ($sig.Status -eq 'UnknownError' -and $params.ContainsKey('TimestampServer')) {
        $params.Remove('TimestampServer')
        $sig = Set-AuthenticodeSignature @params
    }
    if ($sig.Status -ne 'Valid') {
        throw "Authenticode signing failed for ${FilePath}: $($sig.Status) - $($sig.StatusMessage)"
    }
    Write-Output "Signed ($($sig.Status)): $FilePath"
}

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
    public static string BuildIco(string pngPath, string outputDir, string fileName) {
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

        string icoPath = Path.Combine(outputDir, fileName);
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

$vendorDir = Join-Path $PSScriptRoot 'vendor\webview2'
$hostSource = Join-Path $PSScriptRoot 'desktop_host\PythaOneDesktopHost.cs'
$cscExe = 'C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe'

$isccCandidates = @(
    (Get-Command ISCC.exe -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Source -ErrorAction SilentlyContinue),
    (Join-Path ${env:ProgramFiles(x86)} 'Inno Setup 6\ISCC.exe'),
    (Join-Path ${env:ProgramFiles} 'Inno Setup 6\ISCC.exe'),
    (Join-Path $env:LOCALAPPDATA 'Programs\Inno Setup 6\ISCC.exe')
) | Where-Object { $_ -and (Test-Path $_) }
$isccExe = $isccCandidates | Select-Object -First 1

if (-not (Test-Path $cscExe)) {
    throw "Required .NET Framework C# compiler not found: $cscExe"
}
if (-not (Test-Path $hostSource)) {
    throw "Desktop host source not found: $hostSource"
}
foreach ($dll in @('Microsoft.Web.WebView2.Core.dll', 'Microsoft.Web.WebView2.WinForms.dll', 'WebView2Loader.dll')) {
    if (-not (Test-Path (Join-Path $vendorDir $dll))) {
        throw "Missing WebView2 binary in ${vendorDir}: $dll"
    }
}

# Fallback batch installer (also installs into standard Programs path & registers in Windows Apps)
$installBatTemplate = @'
@echo off
setlocal
set "SRC=%~dp0"
set "DEST=%LOCALAPPDATA%\Programs\__PROGRAM_DIR__"

echo Installing __DISPLAY_NAME__...
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command ^
  "$src = $env:SRC.TrimEnd('\'); $dest = $env:DEST; " ^
  "Get-CimInstance Win32_Process | Where-Object { ($_.CommandLine -like ('*' + $dest + '*')) -or ($_.ExecutablePath -and $_.ExecutablePath -like ($dest + '\*')) -or ($_.ExecutablePath -and $_.ExecutablePath -like ('*\PythaOne\__APP_FOLDER__\*')) } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }; " ^
  "Start-Sleep -Milliseconds 300; " ^
  "if (-not (Test-Path $dest)) { New-Item -ItemType Directory -Path $dest -Force | Out-Null }; " ^
  "Remove-Item (Join-Path $dest 'web') -Recurse -Force -ErrorAction SilentlyContinue; " ^
  "Copy-Item -Path (Join-Path $src '*') -Destination $dest -Recurse -Force -Exclude 'Install_*.bat','*.iss'; " ^
  "$ws = New-Object -ComObject WScript.Shell; " ^
  "$desktop = [Environment]::GetFolderPath('Desktop'); " ^
  "$startMenu = Join-Path ([Environment]::GetFolderPath('Programs')) '__START_GROUP__'; " ^
  "if (-not (Test-Path $startMenu)) { New-Item -ItemType Directory -Path $startMenu -Force | Out-Null }; " ^
  "$exePath = Join-Path $dest '__EXE_NAME__'; " ^
  "$icoPath = Join-Path $dest 'app.ico'; " ^
  "$lnkPaths = @(); " ^
  "foreach ($dir in @($desktop, $startMenu)) { " ^
  "  $lnkPath = Join-Path $dir '__DISPLAY_NAME__.lnk'; " ^
  "  $s = $ws.CreateShortcut($lnkPath); " ^
  "  $s.TargetPath = $exePath; " ^
  "  $s.Arguments = ''; " ^
  "  $s.WorkingDirectory = $dest; " ^
  "  $s.IconLocation = $icoPath + ',0'; " ^
  "  $s.Description = '__DESCRIPTION__'; " ^
  "  $s.Save(); " ^
  "  $lnkPaths += $lnkPath; " ^
  "}; " ^
  "& $exePath '--apply-aumid' @lnkPaths; " ^
  "$regPath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\__APP_FOLDER__'; " ^
  "New-Item -Path $regPath -Force | Out-Null; " ^
  "New-ItemProperty -Path $regPath -Name 'DisplayName' -Value '__DISPLAY_NAME__' -Force | Out-Null; " ^
  "New-ItemProperty -Path $regPath -Name 'Publisher' -Value '__PUBLISHER__' -Force | Out-Null; " ^
  "New-ItemProperty -Path $regPath -Name 'DisplayIcon' -Value $icoPath -Force | Out-Null; " ^
  "New-ItemProperty -Path $regPath -Name 'InstallLocation' -Value $dest -Force | Out-Null; " ^
  "New-ItemProperty -Path $regPath -Name 'DisplayVersion' -Value '1.0.0' -Force | Out-Null; " ^
  "New-ItemProperty -Path $regPath -Name 'UninstallString' -Value ('\"' + (Join-Path $dest '__UNINSTALL_BAT__') + '\"') -Force | Out-Null"

if errorlevel 1 (
  echo Installation failed.
  pause
  exit /b 1
)

if exist "%SystemRoot%\System32\ie4uinit.exe" (
  "%SystemRoot%\System32\ie4uinit.exe" -show >nul 2>&1
)

echo.
echo __DISPLAY_NAME__ installed successfully in %DEST%!
echo Desktop and Start Menu shortcuts added.
'@

$uninstallBatTemplate = @'
@echo off
setlocal
set "DEST=%LOCALAPPDATA%\Programs\__PROGRAM_DIR__"
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command ^
  "$dest = $env:DEST; " ^
  "Get-CimInstance Win32_Process | Where-Object { ($_.CommandLine -like ('*' + $dest + '*')) -or ($_.ExecutablePath -and $_.ExecutablePath -like ($dest + '\*')) } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }; " ^
  "$desktopLnk = Join-Path ([Environment]::GetFolderPath('Desktop')) '__DISPLAY_NAME__.lnk'; " ^
  "$startLnk = Join-Path ([Environment]::GetFolderPath('Programs')) '__START_GROUP__\__DISPLAY_NAME__.lnk'; " ^
  "Remove-Item $desktopLnk, $startLnk -Force -ErrorAction SilentlyContinue; " ^
  "Remove-Item 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\__APP_FOLDER__' -Force -ErrorAction SilentlyContinue; " ^
  "if (Test-Path $dest) { Remove-Item $dest -Recurse -Force -ErrorAction SilentlyContinue }"
echo __DISPLAY_NAME__ uninstalled.
'@

$issTemplate = @'
#define MyAppName "__DISPLAY_NAME__"
#define MyAppVersion "__APP_VERSION__"
#define MyAppPublisher "__PUBLISHER__"
#define MyAppExeName "__EXE_NAME__"
#define MyAppId "__INNO_APP_ID__"
#define MyProgramDir "__PROGRAM_DIR__"
#define MyStartGroup "__START_GROUP__"
#define MyAumid "__AUMID__"

[Setup]
AppId={#MyAppId}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppVerName={#MyAppName} {#MyAppVersion}
AppPublisher={#MyAppPublisher}
AppMutex=Local\{#MyAumid}
VersionInfoVersion=__APP_VERSION__.0
VersionInfoCompany=__PUBLISHER__
VersionInfoProductName=__DISPLAY_NAME__
VersionInfoProductVersion=__APP_VERSION__.0
VersionInfoDescription=__DESCRIPTION__
VersionInfoCopyright=Copyright (c) __PUBLISHER__
DefaultDirName={autopf}\{#MyProgramDir}
DefaultGroupName={#MyStartGroup}
AllowNoIcons=yes
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
OutputDir=__DIST_ROOT__
OutputBaseFilename=__SETUP_BASE_NAME__
SetupIconFile=__ICON_PATH__
UninstallDisplayIcon={app}\{#MyAppExeName}
UninstallDisplayName={#MyAppName}
Compression=lzma2/fast
SolidCompression=yes
WizardStyle=modern
CloseApplications=force
CloseApplicationsFilter=*.exe,*.dll
RestartApplications=no
ChangesAssociations=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible

[Languages]
Name: "french"; MessagesFile: "compiler:Languages\French.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[InstallDelete]
Type: filesandordirs; Name: "{localappdata}\PythaOne\__APP_FOLDER__"
Type: files; Name: "{userdesktop}\PythaOne Admin Dashboard.lnk"
Type: files; Name: "{userdesktop}\PythaOne SaaS Console.lnk"

[Files]
Source: "__STAGE_DIR__\*"; DestDir: "{app}"; Excludes: "Install_*.bat,Uninstall_*.bat,README.txt,*.iss"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\{#MyStartGroup}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; WorkingDir: "{app}"; IconFilename: "{app}\app.ico"; AppUserModelID: "{#MyAumid}"; Comment: "__DESCRIPTION__"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; WorkingDir: "{app}"; IconFilename: "{app}\app.ico"; AppUserModelID: "{#MyAumid}"; Comment: "__DESCRIPTION__"; Tasks: desktopicon

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "{cm:LaunchProgram,{#StringChange(MyAppName, '&', '&&')}}"; Flags: nowait postinstall skipifsilent
'@

$readmeTemplate = @'
__DISPLAY_NAME__ - Windows Installer (__SETUP_EXE__)
=======================================================

Installation sur n'importe quel PC Windows 10 / Windows 11 :
1. Lancez directement : __SETUP_EXE__
2. L'assistant installe __DISPLAY_NAME__ dans les dossiers système Windows
   (%LOCALAPPDATA%\Programs\__PROGRAM_DIR__ ou C:\Program Files\__PROGRAM_DIR__).
3. L'icône "__DISPLAY_NAME__" est ajoutée automatiquement sur le Bureau et dans le Menu Démarrer,
   ainsi que dans Paramètres > Applications installées.

Cible configurée (app_url.txt) : __APP_URL__
'@

$appManifestTemplate = @'
<?xml version="1.0" encoding="utf-8"?>
<assembly manifestVersion="1.0" xmlns="urn:schemas-microsoft-com:asm.v1">
  <assemblyIdentity version="__APP_VERSION__.0" name="__AUMID__" type="win32" />
  <description>__DESCRIPTION__</description>
  <trustInfo xmlns="urn:schemas-microsoft-com:asm.v2">
    <security>
      <requestedPrivileges xmlns="urn:schemas-microsoft-com:asm.v3">
        <requestedExecutionLevel level="asInvoker" uiAccess="false" />
      </requestedPrivileges>
    </security>
  </trustInfo>
  <compatibility xmlns="urn:schemas-microsoft-com:compatibility.v1">
    <application>
      <supportedOS Id="{8e0f7a12-bfb3-4fe8-b9a5-48fd50a15a9a}" />
      <supportedOS Id="{1f676c76-80e1-4239-95bb-83d0f6d0da78}" />
    </application>
  </compatibility>
</assembly>
'@

$appMetaTemplate = @'
using System.Drawing;
using System.Reflection;

[assembly: AssemblyTitle("__DISPLAY_NAME__")]
[assembly: AssemblyDescription("__DESCRIPTION__")]
[assembly: AssemblyCompany("__PUBLISHER__")]
[assembly: AssemblyProduct("__DISPLAY_NAME__")]
[assembly: AssemblyCopyright("Copyright (c) __PUBLISHER__")]
[assembly: AssemblyVersion("__APP_VERSION__.0")]
[assembly: AssemblyFileVersion("__APP_VERSION__.0")]

namespace PythaOne.DesktopHost
{
    internal static class AppMeta
    {
        public const string AppUserModelId = "__AUMID__";
        public const string DisplayName = "__DISPLAY_NAME__";
        public const string AppFolder = "__APP_FOLDER__";
        public const int DefaultPort = __PORT__;
        public static readonly Color SplashColor = __SPLASH_COLOR__;
    }
}
'@

$apps = @(
    @{
        Key             = 'admin_dashboard'
        PackageDir      = 'Talim_Admin_Dashboard_Setup'
        SetupBaseName   = 'Talim_Admin_Setup'
        ZipName         = 'Talim_Admin_Dashboard_Windows.zip'
        AppFolder       = 'AdminDashboard'
        ProgramDir      = 'Talim'
        StartGroup      = 'Talim'
        Publisher       = 'Talim'
        InnoAppId       = '{{7D4B6D9A-4E77-4D6D-9B3E-9A57C1A10001}'
        ExeName         = 'TalimAdmin.exe'
        AppUserModelId  = 'Talim.AdminDashboard.Desktop'
        SplashColorExpr = 'Color.White'
        DisplayName     = 'Talim'
        Description     = 'Talim - Administration Dashboard'
        InstallBat      = 'Install_Talim_Admin.bat'
        UninstallBat    = 'Uninstall_Talim_Admin.bat'
        Port            = '58411'
        AppUrl          = $AdminAppUrl
        AppVersion      = '1.0.0'
        BuildWeb        = Join-Path $repoRoot 'admin_dashboard\build\web'
        IconPng         = Join-Path $repoRoot 'admin_dashboard\web\icons\Icon-512.png'
        RunnerIconIco   = Join-Path $repoRoot 'admin_dashboard\windows\runner\resources\app_icon.ico'
    },
    @{
        Key             = 'platform_console'
        PackageDir      = 'Taalim_Console_Dashboard_Setup'
        SetupBaseName   = 'Taalim_Console_Setup'
        ZipName         = 'Taalim_Console_Dashboard_Windows.zip'
        AppFolder       = 'SaaSConsole'
        ProgramDir      = 'TaalimConsole'
        StartGroup      = 'Talim'
        Publisher       = 'Talim'
        InnoAppId       = '{{7D4B6D9A-4E77-4D6D-9B3E-9A57C1A10002}'
        ExeName         = 'TaalimConsole.exe'
        AppUserModelId  = 'Taalim.ConsoleDashboard.Desktop'
        SplashColorExpr = 'Color.FromArgb(248, 250, 252)'
        DisplayName     = 'Taalim Console Dashboard'
        Description     = 'Taalim Console Dashboard - Super Admin SaaS'
        InstallBat      = 'Install_Taalim_Console.bat'
        UninstallBat    = 'Uninstall_Taalim_Console.bat'
        Port            = '58412'
        AppUrl          = $ConsoleAppUrl
        AppVersion      = '1.0.0'
        BuildWeb        = Join-Path $repoRoot 'platform_console\build\web'
        IconPng         = Join-Path $repoRoot 'platform_console\web\icons\Icon-512.png'
        RunnerIconIco   = ''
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

    $icoPath = [MultiSizeIconBuilder]::BuildIco($app.IconPng, $pkgDir, 'app.ico')
    if ($app.RunnerIconIco -and (Test-Path (Split-Path $app.RunnerIconIco -Parent))) {
        Copy-Item -Path $icoPath -Destination $app.RunnerIconIco -Force
    }

    $setupExeName = $app.SetupBaseName + '.exe'
    $tokens = @{
        '__PORT__'            = $app.Port
        '__APP_FOLDER__'      = $app.AppFolder
        '__PROGRAM_DIR__'     = $app.ProgramDir
        '__START_GROUP__'     = $app.StartGroup
        '__PUBLISHER__'       = $app.Publisher
        '__INNO_APP_ID__'     = $app.InnoAppId
        '__EXE_NAME__'        = $app.ExeName
        '__AUMID__'           = $app.AppUserModelId
        '__SPLASH_COLOR__'    = $app.SplashColorExpr
        '__DISPLAY_NAME__'    = $app.DisplayName
        '__DESCRIPTION__'     = $app.Description
        '__INSTALL_BAT__'     = $app.InstallBat
        '__UNINSTALL_BAT__'   = $app.UninstallBat
        '__APP_URL__'         = $app.AppUrl
        '__APP_VERSION__'     = $app.AppVersion
        '__DIST_ROOT__'       = $distRoot
        '__STAGE_DIR__'       = $pkgDir
        '__ICON_PATH__'       = $icoPath
        '__SETUP_BASE_NAME__' = $app.SetupBaseName
        '__SETUP_EXE__'       = $setupExeName
    }

    function Apply-Tokens([string]$text) {
        $res = $text
        foreach ($k in $tokens.Keys) { $res = $res.Replace($k, $tokens[$k]) }
        return $res
    }

    foreach ($dll in @('Microsoft.Web.WebView2.Core.dll', 'Microsoft.Web.WebView2.WinForms.dll', 'WebView2Loader.dll')) {
        Copy-Item -Path (Join-Path $vendorDir $dll) -Destination (Join-Path $pkgDir $dll) -Force
    }

    $metaCsPath = Join-Path $env:TEMP ("PythaOneMeta_" + $app.AppFolder + ".cs")
    $manifestPath = Join-Path $env:TEMP ("PythaOneManifest_" + $app.AppFolder + ".manifest")
    [System.IO.File]::WriteAllText($metaCsPath, (Apply-Tokens $appMetaTemplate), [System.Text.Encoding]::UTF8)
    [System.IO.File]::WriteAllText($manifestPath, (Apply-Tokens $appManifestTemplate), [System.Text.Encoding]::UTF8)

    $exeOutPath = Join-Path $pkgDir $app.ExeName
    & $cscExe /nologo /target:winexe /platform:x64 /optimize+ "/win32icon:$icoPath" "/win32manifest:$manifestPath" "/out:$exeOutPath" `
        "/r:System.dll" "/r:System.Drawing.dll" "/r:System.Windows.Forms.dll" `
        "/r:$(Join-Path $vendorDir 'Microsoft.Web.WebView2.Core.dll')" `
        "/r:$(Join-Path $vendorDir 'Microsoft.Web.WebView2.WinForms.dll')" `
        $hostSource $metaCsPath
    if ($LASTEXITCODE -ne 0) {
        throw "Failed to compile $($app.ExeName)"
    }
    Remove-Item $metaCsPath, $manifestPath -Force -ErrorAction SilentlyContinue
    Invoke-AuthenticodeSign $exeOutPath

    [System.IO.File]::WriteAllText((Join-Path $pkgDir 'app_url.txt'), $app.AppUrl, [System.Text.Encoding]::ASCII)

    $setupExePath = Join-Path $distRoot $setupExeName
    if ($isccExe) {
        $issPath = Join-Path $env:TEMP ($app.SetupBaseName + '.iss')
        $issContent = Apply-Tokens $issTemplate
        [System.IO.File]::WriteAllText($issPath, $issContent, [System.Text.Encoding]::UTF8)
        & $isccExe /Q $issPath
        if ($LASTEXITCODE -ne 0) {
            throw "Inno Setup compilation failed for $setupExeName"
        }
        Remove-Item $issPath -Force -ErrorAction SilentlyContinue
        Invoke-AuthenticodeSign $setupExePath
        Write-Output "Created standalone Windows Setup Installer: $setupExePath"

        # Package clean ZIP containing ONLY the Setup.exe + README (so schools cannot run raw loose files inside Downloads)
        $zipStageDir = Join-Path $env:TEMP ($app.SetupBaseName + '_zip')
        if (Test-Path $zipStageDir) { Remove-Item $zipStageDir -Recurse -Force }
        New-Item -ItemType Directory -Path $zipStageDir -Force | Out-Null
        Copy-Item -Path $setupExePath -Destination (Join-Path $zipStageDir $setupExeName) -Force
        [System.IO.File]::WriteAllText((Join-Path $zipStageDir 'README.txt'), (Apply-Tokens $readmeTemplate), [System.Text.Encoding]::UTF8)

        $zipPath = Join-Path $distRoot $app.ZipName
        if (Test-Path $zipPath) { Remove-Item $zipPath -Force }
        [System.IO.Compression.ZipFile]::CreateFromDirectory($zipStageDir, $zipPath)
        Remove-Item $zipStageDir -Recurse -Force -ErrorAction SilentlyContinue
        Write-Output "Created clean installer ZIP: $zipPath"

        if (-not $SkipDesktopCopy -and (Test-Path $desktopDir)) {
            $desktopSetup = Join-Path $desktopDir $setupExeName
            Copy-Item -Path $setupExePath -Destination $desktopSetup -Force
            Write-Output "Copied standalone installer to Desktop: $desktopSetup"
            $oldDesktopZip = Join-Path $desktopDir $app.ZipName
            if (Test-Path $oldDesktopZip) { Copy-Item -Path $zipPath -Destination $oldDesktopZip -Force }
        }

        if (-not $SkipInstallOnThisPc) {
            $procBase = [System.IO.Path]::GetFileNameWithoutExtension($app.ExeName)
            Get-Process -Name $procBase -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
            Start-Sleep -Milliseconds 300
            Start-Process -FilePath $setupExePath -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/TASKS="desktopicon"' -Wait
            Write-Output "Installed $($app.DisplayName) via Setup to system program folder (with Desktop icon)."
        }
    } else {
        # Fallback if Inno Setup is unavailable: bundle Install_*.bat inside setup folder
        [System.IO.File]::WriteAllText((Join-Path $pkgDir $app.InstallBat), (Apply-Tokens $installBatTemplate), [System.Text.Encoding]::ASCII)
        [System.IO.File]::WriteAllText((Join-Path $pkgDir $app.UninstallBat), (Apply-Tokens $uninstallBatTemplate), [System.Text.Encoding]::ASCII)
        [System.IO.File]::WriteAllText((Join-Path $pkgDir 'README.txt'), (Apply-Tokens $readmeTemplate), [System.Text.Encoding]::UTF8)

        $zipPath = Join-Path $distRoot $app.ZipName
        if (Test-Path $zipPath) { Remove-Item $zipPath -Force }
        [System.IO.Compression.ZipFile]::CreateFromDirectory($pkgDir, $zipPath)
        Write-Output "Created fallback ZIP package: $zipPath"

        if (-not $SkipInstallOnThisPc) {
            Start-Process -FilePath 'cmd.exe' -ArgumentList '/c', "`"$(Join-Path $pkgDir $app.InstallBat)`"" -Wait -NoNewWindow
        }
    }
}

if (-not $SkipInstallOnThisPc) {
    $shellNotifySig = '[DllImport("shell32.dll")] public static extern void SHChangeNotify(int wEventId, int uFlags, IntPtr dwItem1, IntPtr dwItem2);'
    $shellNotifyType = Add-Type -MemberDefinition $shellNotifySig -Name 'Win32ShellNotify' -Namespace 'Win32' -PassThru -ErrorAction SilentlyContinue
    if ($shellNotifyType) {
        $shellNotifyType::SHChangeNotify(0x08000000, 0x0000, [IntPtr]::Zero, [IntPtr]::Zero)
    }
}
