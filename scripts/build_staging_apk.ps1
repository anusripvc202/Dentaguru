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

# 1. Verify current Git branch is 'staging' so we never accidentally build staging APK from 'main'
Push-Location $repoRoot
try {
    $currentBranch = (git branch --show-current | Out-String).Trim()
    if (-not $AllowNonStagingBranch -and $currentBranch -ne 'staging') {
        Write-Error "ABORT: Current Git branch is '$currentBranch'. Switch to 'staging' (git checkout staging) before building the Staging APK, or pass -AllowNonStagingBranch."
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

if ([string]::IsNullOrWhiteSpace($resolvedOtpKey)) {
    Write-Warning "STAGING_OTP_ACCESS_KEY is NOT set in frontend/.dart_defines.local.json, supabase/.env.local, or environment. Edge Function /auth/otp/request will return HTTP 403 (STAGING_OTP_KEY_REQUIRED) until STAGING_OTP_ACCESS_KEY is supplied."
} else {
    Write-Host "STAGING_OTP_ACCESS_KEY detected (value redacted)."
}

# 3. Prepare Flutter dependencies & write UTF-8 (no BOM) staging_dart_defines.json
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
        APP_ENV          = 'staging'
        TEST_API_URL     = 'https://wskeaqayzyyuvuupeiis.supabase.co/functions/v1'
        TEST_SUPABASE_URL = $supabaseUrl
        OTP_TEST_DISPLAY = 'true'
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

    # 4. Build dedicated Android staging flavor APK
    flutter build apk --flavor staging --release --dart-define-from-file=.dart_tool/staging_dart_defines.json
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

    # 5. Binary-verify compiled libapp.so routes strictly to Supabase Edge Functions
    $apkPath = Join-Path $frontendDir 'build\app\outputs\flutter-apk\app-staging-release.apk'
    if (-not (Test-Path $apkPath)) {
        Write-Error "Expected APK not found at $apkPath"
        exit 1
    }

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [System.IO.Compression.ZipFile]::OpenRead($apkPath)
    try {
        $entry = $zip.GetEntry('lib/arm64-v8a/libapp.so')
        $ms = New-Object System.IO.MemoryStream
        $stream = $entry.Open()
        $stream.CopyTo($ms)
        $stream.Close()
        $text = [System.Text.Encoding]::ASCII.GetString($ms.ToArray())
        $ms.Close()

        $hasEdgeSupa = $text.Contains('wskeaqayzyyuvuupeiis.supabase.co')
        $hasLegacyApi = $text.Contains('dentaguru-backend-test.onrender.com') -or $text.Contains('dentaguru-backend.onrender.com')
        $hasDeprecatedSupa = $text.Contains('fommrwxpqzkcktweosgp') -or $text.Contains('ojinzcdldwugpnxrnjcq')

        Write-Host "=== STAGING APK BINARY VERIFICATION ==="
        Write-Host "APK: $apkPath"
        Write-Host "HAS_SUPABASE_EDGE: $hasEdgeSupa"
        Write-Host "HAS_LEGACY_RENDER_API: $hasLegacyApi"
        Write-Host "HAS_DEPRECATED_SUPABASE: $hasDeprecatedSupa"

        if (-not $hasEdgeSupa -or $hasLegacyApi -or $hasDeprecatedSupa) {
            Write-Error "BINARY ISOLATION CHECK FAILED! Do not distribute this APK."
            exit 1
        }
    } finally {
        $zip.Dispose()
    }

    $hash = (Get-FileHash -Algorithm SHA256 $apkPath).Hash
    Write-Host "APK_SHA256: $hash"
    Write-Host "Staging APK ready: $apkPath"
} finally {
    Pop-Location
}
