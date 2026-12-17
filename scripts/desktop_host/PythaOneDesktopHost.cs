using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows.Forms;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;
using Microsoft.Win32;

namespace PythaOne.DesktopHost
{
    [StructLayout(LayoutKind.Sequential, Pack = 4)]
    internal struct PROPERTYKEY
    {
        public Guid fmtid;
        public uint pid;
    }

    [StructLayout(LayoutKind.Explicit)]
    internal struct PROPVARIANT
    {
        [FieldOffset(0)]
        public ushort vt;
        [FieldOffset(8)]
        public IntPtr pwszVal;
    }

    [ComImport]
    [Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IPropertyStore
    {
        int GetCount(out uint cProps);
        int GetAt(uint iProp, out PROPERTYKEY pkey);
        int GetValue(ref PROPERTYKEY key, out PROPVARIANT pv);
        int SetValue(ref PROPERTYKEY key, ref PROPVARIANT pv);
        int Commit();
    }

    internal static class NativeMethods
    {
        [DllImport("shell32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        public static extern int SetCurrentProcessExplicitAppUserModelID(string AppID);

        [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false)]
        public static extern void SHGetPropertyStoreFromParsingName(
            string pszPath,
            IntPtr pbc,
            int flags,
            [In] ref Guid riid,
            [MarshalAs(UnmanagedType.Interface)] out IPropertyStore ppv);

        [DllImport("ole32.dll")]
        public static extern int PropVariantClear(ref PROPVARIANT pvar);

        [DllImport("user32.dll")]
        public static extern bool SetProcessDPIAware();

        [DllImport("user32.dll")]
        public static extern bool SetProcessDpiAwarenessContext(IntPtr dpiFlag);

        [DllImport("user32.dll")]
        public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);

        [DllImport("user32.dll")]
        public static extern bool IsIconic(IntPtr hWnd);

        [DllImport("user32.dll")]
        public static extern bool SetForegroundWindow(IntPtr hWnd);

        [DllImport("user32.dll")]
        public static extern bool EnumWindows(EnumWindowsProc enumProc, IntPtr lParam);

        [DllImport("user32.dll")]
        public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);

        [DllImport("user32.dll")]
        public static extern bool IsWindowVisible(IntPtr hWnd);

        public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);

        public const int SW_RESTORE = 9;
        public static readonly IntPtr DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2 = new IntPtr(-4);

        public static void ApplyShortcutAppId(string lnkPath, string appId)
        {
            if (string.IsNullOrWhiteSpace(lnkPath) || !File.Exists(lnkPath)) return;
            Guid riid = new Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99");
            IPropertyStore store;
            SHGetPropertyStoreFromParsingName(lnkPath, IntPtr.Zero, 2 /* GPS_READWRITE */, ref riid, out store);
            if (store == null) return;
            try
            {
                PROPERTYKEY key = new PROPERTYKEY
                {
                    fmtid = new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3"),
                    pid = 5 // System.AppUserModel.ID
                };
                PROPVARIANT pv = new PROPVARIANT
                {
                    vt = 31, // VT_LPWSTR
                    pwszVal = Marshal.StringToCoTaskMemUni(appId)
                };
                try
                {
                    store.SetValue(ref key, ref pv);
                    store.Commit();
                }
                finally
                {
                    PropVariantClear(ref pv);
                }
            }
            finally
            {
                Marshal.ReleaseComObject(store);
            }
        }
    }

    internal static class StaticWebServer
    {
        private static readonly Dictionary<string, string> MimeTypes =
            new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase)
            {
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

        public static bool IsPortOpen(int port)
        {
            try
            {
                using (var client = new TcpClient())
                {
                    var result = client.BeginConnect(IPAddress.Loopback, port, null, null);
                    bool success = result.AsyncWaitHandle.WaitOne(200, false);
                    if (success && client.Connected)
                    {
                        client.EndConnect(result);
                        return true;
                    }
                }
            }
            catch { }
            return false;
        }

        public static void StartInBackground(int port, string webRoot)
        {
            if (IsPortOpen(port)) return;
            Thread t = new Thread(() => Run(port, webRoot));
            t.IsBackground = true;
            t.Name = "PythaOneStaticServer";
            t.Start();
        }

        private static void Run(int port, string webRoot)
        {
            string fullRoot = Path.GetFullPath(webRoot);
            string fullRootPrefix = fullRoot.TrimEnd(Path.DirectorySeparatorChar) + Path.DirectorySeparatorChar;
            TcpListener listener = null;
            try
            {
                listener = new TcpListener(IPAddress.Loopback, port);
                listener.Start();
                while (true)
                {
                    TcpClient client = listener.AcceptTcpClient();
                    ThreadPool.QueueUserWorkItem(state => HandleClient((TcpClient)state, fullRoot, fullRootPrefix), client);
                }
            }
            catch { }
            finally
            {
                try { if (listener != null) listener.Stop(); } catch { }
            }
        }

        private static void HandleClient(TcpClient client, string fullRoot, string fullRootPrefix)
        {
            try
            {
                client.ReceiveTimeout = 5000;
                client.SendTimeout = 15000;
                using (NetworkStream stream = client.GetStream())
                using (StreamReader reader = new StreamReader(stream, Encoding.ASCII, false, 4096, true))
                {
                    string requestLine = reader.ReadLine();
                    if (string.IsNullOrWhiteSpace(requestLine)) return;
                    while (true)
                    {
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

                    if (!insideRoot)
                    {
                        statusLine = "HTTP/1.1 403 Forbidden";
                        body = Encoding.UTF8.GetBytes("Forbidden");
                        contentType = "text/plain; charset=utf-8";
                        cacheHeader = "no-store";
                    }
                    else
                    {
                        if (!File.Exists(candidate))
                        {
                            candidate = Path.Combine(fullRoot, "index.html");
                            contentType = "text/html; charset=utf-8";
                            cacheHeader = "no-cache, no-store, must-revalidate";
                        }
                        else
                        {
                            string ext = Path.GetExtension(candidate);
                            if (!MimeTypes.TryGetValue(ext, out contentType))
                            {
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
                    if (method != "HEAD" && body.Length > 0)
                    {
                        stream.Write(body, 0, body.Length);
                    }
                    stream.Flush();
                }
            }
            catch { }
            finally
            {
                try { client.Close(); } catch { }
            }
        }
    }

    internal sealed class DesktopAppForm : Form
    {
        private readonly string _targetUrl;
        private readonly string _profileDir;
        private readonly WebView2 _webView;
        private readonly Panel _offlinePanel;
        private readonly Label _offlineLabel;
        private bool _isInitializing;

        public DesktopAppForm(string targetUrl, string profileDir)
        {
            _targetUrl = targetUrl;
            _profileDir = profileDir;

            Text = AppMeta.DisplayName;
            StartPosition = FormStartPosition.CenterScreen;
            Size = new Size(1380, 860);
            MinimumSize = new Size(920, 620);
            WindowState = FormWindowState.Maximized;
            ShowInTaskbar = true;
            BackColor = AppMeta.SplashColor;

            try
            {
                Icon exeIcon = Icon.ExtractAssociatedIcon(Application.ExecutablePath);
                if (exeIcon != null) Icon = exeIcon;
            }
            catch { }

            _webView = new WebView2
            {
                Dock = DockStyle.Fill
            };

            _offlinePanel = new Panel
            {
                Dock = DockStyle.Top,
                Height = 44,
                BackColor = Color.FromArgb(254, 243, 199),
                Visible = false,
                Padding = new Padding(16, 8, 16, 8)
            };

            _offlineLabel = new Label
            {
                Dock = DockStyle.Fill,
                TextAlign = ContentAlignment.MiddleLeft,
                ForeColor = Color.FromArgb(146, 64, 14),
                Font = new Font("Segoe UI", 9.5f, FontStyle.Bold),
                Text = "Connexion au serveur indisponible. Vérifiez Internet ou cliquez sur Réessayer."
            };

            Button retryBtn = new Button
            {
                Dock = DockStyle.Right,
                Width = 110,
                Text = "Réessayer",
                BackColor = Color.FromArgb(217, 119, 6),
                ForeColor = Color.White,
                FlatStyle = FlatStyle.Flat,
                Font = new Font("Segoe UI", 9f, FontStyle.Bold),
                Cursor = Cursors.Hand
            };
            retryBtn.FlatAppearance.BorderSize = 0;
            retryBtn.Click += (s, e) =>
            {
                _offlinePanel.Visible = false;
                if (_webView.CoreWebView2 != null)
                {
                    _webView.CoreWebView2.Navigate(_targetUrl);
                }
                else
                {
                    InitializeWebViewAsync();
                }
            };

            _offlinePanel.Controls.Add(_offlineLabel);
            _offlinePanel.Controls.Add(retryBtn);

            Controls.Add(_webView);
            Controls.Add(_offlinePanel);

            SystemEvents.PowerModeChanged += OnPowerModeChanged;
            FormClosed += (s, e) => SystemEvents.PowerModeChanged -= OnPowerModeChanged;
            Activated += (s, e) => NotifyWebViewFocus();
            Load += (s, e) => InitializeWebViewAsync();
        }

        private static string EscapeJsString(string value)
        {
            if (string.IsNullOrEmpty(value)) return string.Empty;
            return value
                .Replace("\\", "\\\\")
                .Replace("\"", "\\\"")
                .Replace("\r", "")
                .Replace("\n", "");
        }

        private static string DetectWindowsOsName()
        {
            try
            {
                object prodObj = Registry.GetValue(@"HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows NT\CurrentVersion", "ProductName", null);
                object buildObj = Registry.GetValue(@"HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows NT\CurrentVersion", "CurrentBuildNumber", null);
                string product = prodObj != null ? prodObj.ToString() : "Windows";
                int buildNum = 0;
                if (buildObj != null) int.TryParse(buildObj.ToString(), out buildNum);
                if (buildNum >= 22000 && product.IndexOf("Windows 10", StringComparison.OrdinalIgnoreCase) >= 0)
                {
                    product = product.Replace("Windows 10", "Windows 11");
                }
                if (Environment.Is64BitOperatingSystem)
                {
                    return product + " (x64)";
                }
                return product;
            }
            catch
            {
                return Environment.Is64BitOperatingSystem ? "Windows (x64)" : "Windows";
            }
        }

        private async void InitializeWebViewAsync()
        {
            if (_isInitializing) return;
            _isInitializing = true;
            try
            {
                Directory.CreateDirectory(_profileDir);
                CoreWebView2Environment env = await CoreWebView2Environment.CreateAsync(null, _profileDir);
                await _webView.EnsureCoreWebView2Async(env);

                CoreWebView2 core = _webView.CoreWebView2;
                if (core == null) return;

                core.Settings.IsStatusBarEnabled = false;
                core.Settings.AreBrowserAcceleratorKeysEnabled = true;
                core.Settings.AreDefaultContextMenusEnabled = true;
                core.Settings.AreDefaultScriptDialogsEnabled = true;
                core.Settings.IsZoomControlEnabled = true;

                try
                {
                    string machineName = (Environment.MachineName ?? string.Empty).Trim();
                    string winUser = (Environment.UserName ?? string.Empty).Trim();
                    string osLabel = DetectWindowsOsName();
                    if (!string.IsNullOrEmpty(machineName))
                    {
                        string safeAgentHost = machineName.Replace("\r", "").Replace("\n", "").Replace(";", "_");
                        core.Settings.UserAgent = core.Settings.UserAgent + " TalimDesktop/1.0 Host/" + safeAgentHost;
                    }
                    string bootstrapJs = string.Format(
                        "window.__TALIM_DESKTOP_INFO__ = {{ isDesktopApp: true, desktopName: \"{0}\", windowsUser: \"{1}\", osName: \"{2}\", appName: \"{3}\", appFolder: \"{4}\" }};",
                        EscapeJsString(machineName),
                        EscapeJsString(winUser),
                        EscapeJsString(osLabel),
                        EscapeJsString(AppMeta.DisplayName),
                        EscapeJsString(AppMeta.AppFolder)
                    );
                    await core.AddScriptToExecuteOnDocumentCreatedAsync(bootstrapJs);
                }
                catch { }

                core.NewWindowRequested += OnNewWindowRequested;
                core.NavigationCompleted += OnNavigationCompleted;
                core.ProcessFailed += OnWebViewProcessFailed;

                core.Navigate(_targetUrl);
            }
            catch (WebView2RuntimeNotFoundException)
            {
                FallbackToBrowser(_targetUrl);
                Close();
            }
            catch (Exception ex)
            {
                _offlineLabel.Text = "Erreur WebView2: " + ex.Message;
                _offlinePanel.Visible = true;
            }
            finally
            {
                _isInitializing = false;
            }
        }

        private void OnNewWindowRequested(object sender, CoreWebView2NewWindowRequestedEventArgs e)
        {
            if (string.IsNullOrWhiteSpace(e.Uri)) return;
            Uri parsed;
            if (!Uri.TryCreate(e.Uri, UriKind.Absolute, out parsed)) return;
            if (parsed.Scheme != Uri.UriSchemeHttp && parsed.Scheme != Uri.UriSchemeHttps) return;
            e.Handled = true;
            try
            {
                Process.Start(new ProcessStartInfo(parsed.AbsoluteUri) { UseShellExecute = true });
            }
            catch { }
        }

        private void OnNavigationCompleted(object sender, CoreWebView2NavigationCompletedEventArgs e)
        {
            if (IsDisposed) return;
            if (!e.IsSuccess && e.WebErrorStatus != CoreWebView2WebErrorStatus.OperationCanceled)
            {
                _offlinePanel.Visible = true;
            }
            else
            {
                _offlinePanel.Visible = false;
            }
        }

        private void OnWebViewProcessFailed(object sender, CoreWebView2ProcessFailedEventArgs e)
        {
            if (IsDisposed || !IsHandleCreated) return;
            try
            {
                BeginInvoke(new Action(() =>
                {
                    if (e.ProcessFailedKind == CoreWebView2ProcessFailedKind.BrowserProcessExited)
                    {
                        InitializeWebViewAsync();
                    }
                    else if (_webView.CoreWebView2 != null)
                    {
                        _webView.CoreWebView2.Reload();
                    }
                }));
            }
            catch { }
        }

        private void OnPowerModeChanged(object sender, PowerModeChangedEventArgs e)
        {
            if (e.Mode != PowerModes.Resume || IsDisposed || !IsHandleCreated) return;
            try
            {
                BeginInvoke(new Action(() =>
                {
                    ShowInTaskbar = true;
                    NotifyWebViewFocus();
                }));
            }
            catch { }
        }

        private void NotifyWebViewFocus()
        {
            if (IsDisposed || _webView.CoreWebView2 == null) return;
            try
            {
                _webView.CoreWebView2.ExecuteScriptAsync("window.dispatchEvent(new Event('focus'));");
            }
            catch { }
        }

        internal static void FallbackToBrowser(string url)
        {
            string exeDir = Path.GetDirectoryName(Application.ExecutablePath);
            string fallbackProfile = Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                "Talim",
                AppMeta.AppFolder,
                "profile"
            );
            string[] candidates = new[]
            {
                Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "Google", "Chrome", "Application", "chrome.exe"),
                Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86), "Google", "Chrome", "Application", "chrome.exe"),
                Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Google", "Chrome", "Application", "chrome.exe"),
                Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86), "Microsoft", "Edge", "Application", "msedge.exe"),
                Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "Microsoft", "Edge", "Application", "msedge.exe")
            };

            foreach (string exe in candidates)
            {
                if (File.Exists(exe))
                {
                    Process.Start(new ProcessStartInfo
                    {
                        FileName = exe,
                        Arguments = string.Format("--app=\"{0}\" --user-data-dir=\"{1}\" --no-first-run --no-default-browser-check", url, fallbackProfile),
                        WorkingDirectory = exeDir,
                        UseShellExecute = false
                    });
                    return;
                }
            }
            Process.Start(new ProcessStartInfo(url) { UseShellExecute = true });
        }
    }

    internal static class Program
    {
        private static void EnableHighDpi()
        {
            try
            {
                NativeMethods.SetProcessDpiAwarenessContext(NativeMethods.DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
            }
            catch
            {
                try { NativeMethods.SetProcessDPIAware(); } catch { }
            }
        }

        private static bool BringExistingInstanceToFront()
        {
            int currentPid;
            string currentExe;
            using (Process self = Process.GetCurrentProcess())
            {
                currentPid = self.Id;
                currentExe = self.MainModule != null ? self.MainModule.FileName : Application.ExecutablePath;
            }

            HashSet<int> matchingPids = new HashSet<int>();
            foreach (Process p in Process.GetProcessesByName(Path.GetFileNameWithoutExtension(currentExe)))
            {
                try
                {
                    if (p.Id == currentPid) continue;
                    if (p.MainModule != null && p.MainModule.FileName.Equals(currentExe, StringComparison.OrdinalIgnoreCase))
                    {
                        matchingPids.Add(p.Id);
                    }
                }
                catch { }
            }

            if (matchingPids.Count == 0) return false;

            IntPtr foundHwnd = IntPtr.Zero;
            NativeMethods.EnumWindows((hwnd, lParam) =>
            {
                uint pid;
                NativeMethods.GetWindowThreadProcessId(hwnd, out pid);
                if (matchingPids.Contains((int)pid) && NativeMethods.IsWindowVisible(hwnd))
                {
                    foundHwnd = hwnd;
                    return false;
                }
                return true;
            }, IntPtr.Zero);

            if (foundHwnd != IntPtr.Zero)
            {
                if (NativeMethods.IsIconic(foundHwnd))
                {
                    NativeMethods.ShowWindow(foundHwnd, NativeMethods.SW_RESTORE);
                }
                NativeMethods.SetForegroundWindow(foundHwnd);
                return true;
            }
            return false;
        }

        private static string ResolveTargetUrl(string exeDir)
        {
            string urlFile = Path.Combine(exeDir, "app_url.txt");
            string configured = null;
            if (File.Exists(urlFile))
            {
                try
                {
                    configured = (File.ReadAllText(urlFile) ?? string.Empty).Trim();
                }
                catch { }
            }

            if (!string.IsNullOrWhiteSpace(configured) &&
                (configured.StartsWith("https://", StringComparison.OrdinalIgnoreCase) ||
                 configured.StartsWith("http://", StringComparison.OrdinalIgnoreCase)))
            {
                return configured;
            }

            string webDir = Path.Combine(exeDir, "web");
            StaticWebServer.StartInBackground(AppMeta.DefaultPort, webDir);

            for (int i = 0; i < 20; i++)
            {
                if (StaticWebServer.IsPortOpen(AppMeta.DefaultPort)) break;
                Thread.Sleep(50);
            }
            return "http://127.0.0.1:" + AppMeta.DefaultPort;
        }

        [STAThread]
        private static void Main(string[] args)
        {
            if (args != null && args.Length >= 2 && args[0] == "--apply-aumid")
            {
                for (int i = 1; i < args.Length; i++)
                {
                    try { NativeMethods.ApplyShortcutAppId(args[i], AppMeta.AppUserModelId); } catch { }
                }
                return;
            }

            NativeMethods.SetCurrentProcessExplicitAppUserModelID(AppMeta.AppUserModelId);
            EnableHighDpi();

            bool createdNew;
            using (Mutex instanceMutex = new Mutex(true, "Local\\" + AppMeta.AppUserModelId, out createdNew))
            {
                if (!createdNew)
                {
                    if (BringExistingInstanceToFront()) return;
                }

                Application.EnableVisualStyles();
                Application.SetCompatibleTextRenderingDefault(false);

                string exeDir = Path.GetDirectoryName(Application.ExecutablePath);
                string targetUrl = ResolveTargetUrl(exeDir);
                string profileDir = Path.Combine(
                    Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                    "Talim",
                    AppMeta.AppFolder,
                    "webview_profile"
                );

                Application.Run(new DesktopAppForm(targetUrl, profileDir));
            }
        }
    }
}
