param(
    [int]$Port = 58411,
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