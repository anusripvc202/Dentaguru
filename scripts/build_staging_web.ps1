param(
    [string]$StagingOtpAccessKey = '',
    [switch]$Clean,
    [switch]$AllowNonStagingBranch
)

$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
$frontendDir = Join-Path $repoRoot 'frontend'
$localDefinesFile = Join-Path $frontendDir '.dart_defines.local.json'
$supabaseEnvLocal = Join-Path $repoRoot 'supabase\.env.local'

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

# 2. Resolve Supabase Edge credentials (without referencing deprecated Render/backend/.env)
$supabaseUrl = 'https://wskeaqayzyyuvuupeiis.supabase.co'
$supabaseAnonKey = ''
$resolvedOtpKey = $StagingOtpAccessKey.Trim()

if (Test-Path $localDefinesFile) {
    $localCfg = Get-Content -Path $localDefinesFile -Raw | ConvertFrom-Json
    if ($localCfg.TEST_SUPABASE_URL) { $supabaseUrl = ([string]$localCfg.TEST_SUPABASE_URL).Trim() }
    if ($localCfg.TEST_SUPABASE_ANON_KEY) { $supabaseAnonKey = ([string]$localCfg.TEST_SUPABASE_ANON_KEY).Trim() }
    if (-not $resolvedOtpKey -and $localCfg.STAGING_OTP_ACCESS_KEY) {
        $resolvedOtpKey = ([string]$localCfg.STAGING_OTP_ACCESS_KEY).Trim()
    }
}

if (-not $resolvedOtpKey -and (Test-Path $supabaseEnvLocal)) {
    foreach ($line in Get-Content $supabaseEnvLocal) {
        $t = $line.Trim()
        if ($t -match '^STAGING_OTP_ACCESS_KEY\s*=\s*(.+)$') {
            $resolvedOtpKey = $Matches[1].Trim().Trim('"').Trim("'")
        }
    }
}
if (-not $resolvedOtpKey -and $env:STAGING_OTP_ACCESS_KEY) {
    $resolvedOtpKey = $env:STAGING_OTP_ACCESS_KEY.Trim()
}

if ($supabaseUrl.ToLowerInvariant() -match 'fommrwxpqzkcktweosgp|ojinzcdldwugpnxrnjcq' -or -not $supabaseUrl.ToLowerInvariant().Contains('wskeaqayzyyuvuupeiis')) {
    Write-Error "ABORT: SUPABASE_URL ($supabaseUrl) must target wskeaqayzyyuvuupeiis."
    exit 1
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
        APP_ENV           = 'staging'
        TEST_API_URL      = 'https://wskeaqayzyyuvuupeiis.supabase.co/functions/v1'
        TEST_SUPABASE_URL = $supabaseUrl
        OTP_TEST_DISPLAY  = 'true'
    }
    if (-not [string]::IsNullOrWhiteSpace($supabaseAnonKey)) {
        $defines['TEST_SUPABASE_ANON_KEY'] = $supabaseAnonKey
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
    $hasEdgeSupa = $jsText.Contains('wskeaqayzyyuvuupeiis.supabase.co')
    $hasLegacyApi = $jsText.Contains('dentaguru-backend-test.onrender.com') -or $jsText.Contains('dentaguru-backend.onrender.com')
    $hasDeprecatedSupa = $jsText.Contains('fommrwxpqzkcktweosgp') -or $jsText.Contains('ojinzcdldwugpnxrnjcq')
    $hasLocalhost5000 = $jsText.Contains('localhost:5000')

    Write-Host "=== STAGING WEB BUNDLE VERIFICATION ==="
    Write-Host "WEB_BUNDLE: $mainJsPath"
    Write-Host "HAS_SUPABASE_EDGE: $hasEdgeSupa"
    Write-Host "HAS_LEGACY_RENDER_API: $hasLegacyApi"
    Write-Host "HAS_DEPRECATED_SUPABASE: $hasDeprecatedSupa"
    Write-Host "HAS_LOCALHOST_5000: $hasLocalhost5000"

    if (-not $hasEdgeSupa -or $hasLegacyApi -or $hasDeprecatedSupa -or $hasLocalhost5000) {
        Write-Error "STAGING WEB BUNDLE VERIFICATION FAILED!"
        exit 1
    }
    Write-Host "Staging Web bundle verified ready at build\web"
} finally {
    Pop-Location
}
