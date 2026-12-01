param(
    [string]$StagingOtpAccessKey = '',
    [switch]$Clean,
    [switch]$AllowNonStagingBranch
)

$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
$backendDir = Join-Path $repoRoot 'backend'
$frontendDir = Join-Path $repoRoot 'frontend'
$envFile = Join-Path $backendDir '.env'

# 1. Verify current Git branch is 'staging'
Push-Location $repoRoot
try {
    $currentBranch = (git branch --show-current | Out-String).Trim()
    if (-not $AllowNonStagingBranch -and $currentBranch -ne 'staging') {
        Write-Error "ABORT: Current Git branch is '$currentBranch'. Switch to 'staging' before building Staging Web, or pass -AllowNonStagingBranch."
        exit 1
    }
    Write-Host "Git branch verified: $currentBranch"
} finally {
    Pop-Location
}

# 2. Read staging Supabase credentials (and optional STAGING_OTP_ACCESS_KEY) from gitignored backend/.env
if (-not (Test-Path $envFile)) {
    Write-Error "Missing $envFile. Configure staging SUPABASE_URL, SUPABASE_ANON_KEY, and STAGING_OTP_ACCESS_KEY in backend/.env."
    exit 1
}

$envValues = @{}
foreach ($line in Get-Content $envFile) {
    $trimmed = $line.Trim()
    if (-not $trimmed -or $trimmed.StartsWith('#')) { continue }
    $idx = $trimmed.IndexOf('=')
    if ($idx -lt 1) { continue }
    $k = $trimmed.Substring(0, $idx).Trim()
    $v = $trimmed.Substring($idx + 1).Trim()
    if (($v.StartsWith('"') -and $v.EndsWith('"')) -or ($v.StartsWith("'") -and $v.EndsWith("'"))) {
        if ($v.Length -ge 2) { $v = $v.Substring(1, $v.Length - 2) }
    }
    $envValues[$k] = $v
}

$supabaseUrl = ($envValues['SUPABASE_URL'] | Out-String).Trim()
$supabaseAnonKey = ($envValues['SUPABASE_ANON_KEY'] | Out-String).Trim()

if ([string]::IsNullOrWhiteSpace($supabaseUrl) -or [string]::IsNullOrWhiteSpace($supabaseAnonKey)) {
    Write-Error "SUPABASE_URL or SUPABASE_ANON_KEY is missing in $envFile."
    exit 1
}

if (-not $supabaseUrl.ToLowerInvariant().Contains('ojinzcdldwugpnxrnjcq') -or $supabaseUrl.ToLowerInvariant().Contains('fommrwxpqzkcktweosgp')) {
    Write-Error "ABORT: backend/.env SUPABASE_URL ($supabaseUrl) is NOT the staging project (ojinzcdldwugpnxrnjcq)."
    exit 1
}

$resolvedOtpKey = $StagingOtpAccessKey.Trim()
if (-not $resolvedOtpKey -and $env:STAGING_OTP_ACCESS_KEY) {
    $resolvedOtpKey = $env:STAGING_OTP_ACCESS_KEY.Trim()
}
if (-not $resolvedOtpKey -and $envValues.ContainsKey('STAGING_OTP_ACCESS_KEY')) {
    $resolvedOtpKey = ($envValues['STAGING_OTP_ACCESS_KEY'] | Out-String).Trim()
}

# 3. Write centralized staging_dart_defines.json & build Staging Web bundle
Push-Location $frontendDir
try {
    if ($Clean) {
        flutter clean
        if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    }
    flutter pub get
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

    $dartToolDir = Join-Path $frontendDir '.dart_tool'
    if (-not (Test-Path $dartToolDir)) {
        New-Item -ItemType Directory -Path $dartToolDir -Force | Out-Null
    }

    $defines = [ordered]@{
        APP_ENV                = 'staging'
        TEST_API_URL           = 'https://dentaguru-backend-test.onrender.com/api/v1'
        TEST_SUPABASE_URL      = $supabaseUrl
        TEST_SUPABASE_ANON_KEY = $supabaseAnonKey
        OTP_TEST_DISPLAY       = 'true'
    }
    if (-not [string]::IsNullOrWhiteSpace($resolvedOtpKey)) {
        $defines['STAGING_OTP_ACCESS_KEY'] = $resolvedOtpKey
    }

    $definesPath = Join-Path $dartToolDir 'staging_dart_defines.json'
    $definesJson = ($defines | ConvertTo-Json -Depth 2)
    [System.IO.File]::WriteAllText($definesPath, $definesJson + "`n", [System.Text.UTF8Encoding]::new($false))

    flutter build web --release --dart-define-from-file=.dart_tool/staging_dart_defines.json
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

    $mainJsPath = Join-Path $frontendDir 'build\web\main.dart.js'
    if (-not (Test-Path $mainJsPath)) {
        Write-Error "Expected Web bundle not found at $mainJsPath"
        exit 1
    }

    $jsText = Get-Content -Path $mainJsPath -Raw
    $hasStagingApi = $jsText.Contains('dentaguru-backend-test.onrender.com')
    $hasStagingSupa = $jsText.Contains('ojinzcdldwugpnxrnjcq')
    $hasProdApi = $jsText.Contains('dentaguru-backend.onrender.com')
    $hasProdSupa = $jsText.Contains('fommrwxpqzkcktweosgp')
    $hasLocalhost5000 = $jsText.Contains('localhost:5000')

    Write-Host "=== STAGING WEB BUNDLE VERIFICATION ==="
    Write-Host "WEB_BUNDLE: $mainJsPath"
    Write-Host "HAS_STAGING_BACKEND: $hasStagingApi"
    Write-Host "HAS_STAGING_SUPABASE: $hasStagingSupa"
    Write-Host "HAS_PROD_BACKEND: $hasProdApi"
    Write-Host "HAS_PROD_SUPABASE: $hasProdSupa"
    Write-Host "HAS_LOCALHOST_5000: $hasLocalhost5000"

    if (-not $hasStagingApi -or -not $hasStagingSupa -or $hasProdApi -or $hasProdSupa -or $hasLocalhost5000) {
        Write-Error "STAGING WEB ISOLATION CHECK FAILED! Do not deploy this bundle."
        exit 1
    }

    Write-Host "Staging Web build ready: $(Join-Path $frontendDir 'build\web')"
} finally {
    Pop-Location
}
