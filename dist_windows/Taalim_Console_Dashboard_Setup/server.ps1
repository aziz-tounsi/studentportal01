param(
    [int]$Port = 58412,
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

$serverCode = 'using System;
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

                string[] parts = requestLine.Split('' '');
                string method = parts.Length >= 1 ? parts[0].ToUpperInvariant() : "GET";
                string rawTarget = parts.Length >= 2 ? parts[1] : "/";
                int qIdx = rawTarget.IndexOf(''?'');
                string pathPart = qIdx >= 0 ? rawTarget.Substring(0, qIdx) : rawTarget;
                string pathOnly = Uri.UnescapeDataString(pathPart).TrimStart(''/'');
                if (string.IsNullOrEmpty(pathOnly)) pathOnly = "index.html";

                string safeRel = pathOnly.Replace(''/'', Path.DirectorySeparatorChar);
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
}'

if (-not ([System.Management.Automation.PSTypeName]'PythaOneStaticServer').Type) {
    Add-Type -TypeDefinition $serverCode -Language CSharp
}

[PythaOneStaticServer]::Run($Port, $WebRoot)