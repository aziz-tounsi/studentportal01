param(
    [string]$AdminUrl = '',
    [string]$ConsoleUrl = '',
    [string]$VercelToken = $env:VERCEL_TOKEN,
    [switch]$SkipBuild,
    [switch]$SkipPackage
)

$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path $PSScriptRoot -Parent
$configFile = Join-Path $PSScriptRoot 'vercel_targets.json'
$packageScript = Join-Path $PSScriptRoot 'package_windows_apps.ps1'

if (-not (Get-Command vercel -ErrorAction SilentlyContinue)) {
    throw 'Vercel CLI not found. Install it with: npm i -g vercel'
}

$targets = @{
    admin_url   = $AdminUrl
    console_url = $ConsoleUrl
}

if (Test-Path $configFile) {
    $saved = Get-Content $configFile -Raw | ConvertFrom-Json
    if ([string]::IsNullOrWhiteSpace($targets.admin_url) -and $saved.admin_url) {
        $targets.admin_url = [string]$saved.admin_url
    }
    if ([string]::IsNullOrWhiteSpace($targets.console_url) -and $saved.console_url) {
        $targets.console_url = [string]$saved.console_url
    }
}

$buildNumber = Get-Date -Format 'yyMMddHHmm'

if (-not $SkipBuild) {
    Write-Output "Building admin_dashboard web (build-number=$buildNumber)..."
    Push-Location (Join-Path $repoRoot 'admin_dashboard')
    try {
        flutter build web --no-tree-shake-icons --pwa-strategy=none --no-wasm-dry-run --build-number=$buildNumber
        if ($LASTEXITCODE -ne 0) { throw 'admin_dashboard web build failed.' }
    } finally {
        Pop-Location
    }

    Write-Output "Building platform_console web (build-number=$buildNumber)..."
    Push-Location (Join-Path $repoRoot 'platform_console')
    try {
        flutter build web --no-tree-shake-icons --pwa-strategy=none --no-wasm-dry-run --build-number=$buildNumber
        if ($LASTEXITCODE -ne 0) { throw 'platform_console web build failed.' }
    } finally {
        Pop-Location
    }
}

function Invoke-Vercel {
    param([string[]]$VercelArgs)
    $prevPref = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $raw = & vercel @VercelArgs 2>&1
        $code = $LASTEXITCODE
        $lines = $raw | ForEach-Object { $_.ToString() }
        return @{
            ExitCode = $code
            Text     = ($lines -join "`n")
        }
    } finally {
        $ErrorActionPreference = $prevPref
    }
}

function Deploy-VercelFolder {
    param([string]$Folder, [string]$ProjectName)

    $tokenArgs = @()
    if (-not [string]::IsNullOrWhiteSpace($VercelToken)) {
        $tokenArgs = @('--token', $VercelToken)
    }

    Push-Location $Folder
    try {
        $inspectRes = Invoke-Vercel (@('project', 'inspect', $ProjectName) + $tokenArgs)
        if ($inspectRes.ExitCode -ne 0) {
            Write-Host "Creating Vercel project '$ProjectName'..."
            $addRes = Invoke-Vercel (@('project', 'add', $ProjectName) + $tokenArgs)
            if ($addRes.ExitCode -ne 0) {
                throw "Failed to create Vercel project '$ProjectName':`n$($addRes.Text)"
            }
        }

        $linkRes = Invoke-Vercel (@('link', '--yes', '--project', $ProjectName) + $tokenArgs)
        if ($linkRes.ExitCode -ne 0) {
            throw "Failed to link Vercel project '$ProjectName':`n$($linkRes.Text)"
        }

        $deployRes = Invoke-Vercel (@('deploy', '--prod', '--yes') + $tokenArgs)
        if ($deployRes.ExitCode -ne 0) {
            throw "Vercel deploy failed for '$ProjectName':`n$($deployRes.Text)"
        }

        $deployText = $deployRes.Text
        Write-Host $deployText
        $urls = $deployText | Select-String -Pattern 'https://[a-zA-Z0-9\-\.]+\.vercel\.app' -AllMatches |
            ForEach-Object { $_.Matches } | ForEach-Object { $_.Value } | Select-Object -Unique
        $canonical = $urls | Where-Object { $_ -eq "https://$ProjectName.vercel.app" } | Select-Object -First 1
        if (-not $canonical) { $canonical = $urls | Select-Object -Last 1 }
        if ([string]::IsNullOrWhiteSpace($canonical)) {
            throw "Could not parse Vercel URL for '$ProjectName' from output:`n$deployText"
        }
        return [string]$canonical
    } finally {
        Pop-Location
    }
}

Write-Output 'Deploying admin_dashboard/build/web to Vercel...'
$liveAdminUrl = Deploy-VercelFolder -Folder (Join-Path $repoRoot 'admin_dashboard\build\web') -ProjectName 'talim-admin-dashboard'
if (-not [string]::IsNullOrWhiteSpace($targets.admin_url)) { $liveAdminUrl = $targets.admin_url }
Write-Output "Admin Dashboard live URL: $liveAdminUrl"

Write-Output 'Deploying platform_console/build/web to Vercel...'
$liveConsoleUrl = Deploy-VercelFolder -Folder (Join-Path $repoRoot 'platform_console\build\web') -ProjectName 'taalim-console-dashboard'
if (-not [string]::IsNullOrWhiteSpace($targets.console_url)) { $liveConsoleUrl = $targets.console_url }
Write-Output "SaaS Console live URL: $liveConsoleUrl"

@{
    admin_url   = $liveAdminUrl
    console_url = $liveConsoleUrl
    updated_at  = (Get-Date -Format 'o')
    build       = $buildNumber
} | ConvertTo-Json | Set-Content -Path $configFile -Encoding UTF8

if (-not $SkipPackage) {
    & $packageScript -AdminAppUrl $liveAdminUrl -ConsoleAppUrl $liveConsoleUrl
}

Write-Output 'Done! Every installed PC pointing to these URLs will now pull updates automatically without reinstalling.'
