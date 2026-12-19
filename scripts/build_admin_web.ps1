param(
    [ValidateSet('production', 'staging')]
    [string]$Environment = 'production',
    [string]$StagingOtpAccessKey = '',
    [switch]$Clean,
    [switch]$EnableStagingOnScreenOtp
)

$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
$frontendDir = Join-Path $repoRoot 'frontend'
$localDefinesFile = Join-Path $frontendDir '.dart_defines.local.json'
$supabaseEnvLocal = Join-Path $repoRoot 'supabase\.env.local'
$outputDir = Join-Path $frontendDir 'build\admin_web'

$expectedProjectRef = 'wskeaqayzyyuvuupeiis'
$edgeSupabaseUrl = "https://$expectedProjectRef.supabase.co"
$edgeFunctionsUrl = "$edgeSupabaseUrl/functions/v1"
$supabaseAnonKey = ''
$resolvedOtpKey = ''

if (Test-Path $localDefinesFile) {
    $localCfg = Get-Content -Path $localDefinesFile -Raw | ConvertFrom-Json
    if ($localCfg.TEST_SUPABASE_URL) {
        $cfgUrl = ([string]$localCfg.TEST_SUPABASE_URL).Trim().ToLowerInvariant()
        if ($cfgUrl -match 'fommrwxpqzkcktweosgp|ojinzcdldwugpnxrnjcq' -or -not $cfgUrl.Contains($expectedProjectRef)) {
            Write-Error "ABORT: TEST_SUPABASE_URL in $localDefinesFile must target $expectedProjectRef."
            exit 1
        }
    }
    if ($localCfg.TEST_SUPABASE_ANON_KEY) {
        $supabaseAnonKey = ([string]$localCfg.TEST_SUPABASE_ANON_KEY).Trim()
    }
}

if ($Environment -eq 'staging' -and $EnableStagingOnScreenOtp) {
    $resolvedOtpKey = $StagingOtpAccessKey.Trim()
    if (-not $resolvedOtpKey -and (Test-Path $localDefinesFile)) {
        $localCfg = Get-Content -Path $localDefinesFile -Raw | ConvertFrom-Json
        if ($localCfg.STAGING_OTP_ACCESS_KEY) {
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
}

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
        APP_ENV            = $Environment
        EDGE_FUNCTIONS_URL = $edgeFunctionsUrl
        TEST_API_URL       = $edgeFunctionsUrl
        TEST_SUPABASE_URL  = $edgeSupabaseUrl
        OTP_TEST_DISPLAY   = if ($Environment -eq 'staging' -and $EnableStagingOnScreenOtp) { 'true' } else { 'false' }
    }
    if (-not [string]::IsNullOrWhiteSpace($supabaseAnonKey)) {
        $defines['SUPABASE_ANON_KEY'] = $supabaseAnonKey
        $defines['TEST_SUPABASE_ANON_KEY'] = $supabaseAnonKey
    }
    if ($Environment -eq 'staging' -and $EnableStagingOnScreenOtp -and -not [string]::IsNullOrWhiteSpace($resolvedOtpKey)) {
        $defines['STAGING_OTP_ACCESS_KEY'] = $resolvedOtpKey
    }

    $definesPath = Join-Path $dartToolDir "admin_web_${Environment}_dart_defines.json"
    [System.IO.File]::WriteAllText(
        $definesPath,
        ($defines | ConvertTo-Json -Depth 2) + "`n",
        [System.Text.UTF8Encoding]::new($false)
    )

    Write-Host "Building GS HEALTH Admin Web ($Environment) -> $outputDir"
    flutter build web --release -t lib/main_admin_web.dart -o build/admin_web "--dart-define-from-file=.dart_tool/admin_web_${Environment}_dart_defines.json"
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

    $mainJsPath = Join-Path $outputDir 'main.dart.js'
    if (-not (Test-Path $mainJsPath)) {
        Write-Error "Expected Admin Web bundle not found at $mainJsPath"
        exit 1
    }

    $jsText = Get-Content -Path $mainJsPath -Raw
    $hasActiveEdge = $jsText.Contains("$expectedProjectRef.supabase.co/functions/v1") -or $jsText.Contains("$expectedProjectRef.supabase.co")
    $hasDashboardMetrics = $jsText.Contains('dashboard-metrics')

    # Reject actual executable legacy URLs (do NOT false-positive on bare ref IDs in rejection guards
    # or the escaped `https?://ojinzcdldwugpnxrnjcq\.supabase\.co` rewrite regex in normalizeStoragePhotoUrl).
    $hasExecutableRenderUrl = $jsText -match 'https?://[a-z0-9-]*dentaguru-backend[a-z0-9-]*\.onrender\.com'
    $hasExecutableDeprecatedSupaUrl = $jsText -match 'https?://(fommrwxpqzkcktweosgp|ojinzcdldwugpnxrnjcq)\.supabase\.co'
    $hasExecutableLocalhost5000 = $jsText -match 'https?://(localhost|127\.0\.0\.1|10\.0\.2\.2):5000'
    $hasPrivateKeyMaterial = $jsText -match '-----BEGIN (RSA |EC |)PRIVATE KEY-----|SUPABASE_SERVICE_ROLE_KEY\s*=|JWT_SECRET\s*=|REFRESH_SECRET\s*='

    # Decode every embedded JWT inside main.dart.js and verify none carry service_role or deprecated project refs.
    $hasServiceRoleJwt = $false
    $hasDeprecatedRefJwt = $false
    $jwtMatches = [regex]::Matches($jsText, 'eyJ[A-Za-z0-9_-]{8,}\.eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}')
    $uniqueJwts = $jwtMatches | ForEach-Object { $_.Value } | Select-Object -Unique
    foreach ($tok in $uniqueJwts) {
        try {
            $parts = $tok.Split('.')
            if ($parts.Length -eq 3) {
                $b64 = $parts[1].Replace('-', '+').Replace('_', '/')
                switch ($b64.Length % 4) {
                    2 { $b64 += '==' }
                    3 { $b64 += '=' }
                }
                $payloadJson = [System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String($b64))
                $claims = $payloadJson | ConvertFrom-Json
                $role = ([string]$claims.role).Trim().ToLowerInvariant()
                $ref = ([string]$claims.ref).Trim().ToLowerInvariant()
                if ($role -eq 'service_role' -or $role -eq 'supabase_admin') { $hasServiceRoleJwt = $true }
                if ($ref -eq 'fommrwxpqzkcktweosgp' -or $ref -eq 'ojinzcdldwugpnxrnjcq') { $hasDeprecatedRefJwt = $true }
            }
        } catch {
            # Ignore non-JSON accidental matches
        }
    }

    # Check staging OTP access key presence strictly as a boolean (NEVER print its value!).
    $stagingKeyEmbeddedInBundle = $false
    if (-not [string]::IsNullOrWhiteSpace($resolvedOtpKey)) {
        $stagingKeyEmbeddedInBundle = $jsText.Contains($resolvedOtpKey)
    }
    $stagingKeyForbiddenAndPresent = ($Environment -eq 'production') -and $stagingKeyEmbeddedInBundle

    Write-Host "=== ADMIN WEB BUNDLE VERIFICATION ==="
    Write-Host "OUTPUT: $outputDir"
    Write-Host "ENV: $Environment"
    Write-Host "ON_SCREEN_OTP_QA_FLAG: $($defines['OTP_TEST_DISPLAY'])"
    Write-Host "HAS_ACTIVE_SUPABASE_EDGE ($expectedProjectRef): $hasActiveEdge"
    Write-Host "HAS_DASHBOARD_METRICS_ENDPOINT: $hasDashboardMetrics"
    Write-Host "HAS_EXECUTABLE_LEGACY_RENDER_URL: $hasExecutableRenderUrl"
    Write-Host "HAS_EXECUTABLE_DEPRECATED_SUPABASE_URL: $hasExecutableDeprecatedSupaUrl"
    Write-Host "HAS_EXECUTABLE_LOCALHOST_5000_URL: $hasExecutableLocalhost5000"
    Write-Host "EMBEDDED_JWTS_INSPECTED: $(@($uniqueJwts).Count)"
    Write-Host "HAS_SERVICE_ROLE_JWT: $hasServiceRoleJwt"
    Write-Host "HAS_DEPRECATED_REF_JWT: $hasDeprecatedRefJwt"
    Write-Host "HAS_PRIVATE_KEY_MATERIAL: $hasPrivateKeyMaterial"
    Write-Host "STAGING_OTP_KEY_EMBEDDED (boolean only, never logged): $stagingKeyEmbeddedInBundle"
    if ($Environment -eq 'staging' -and $EnableStagingOnScreenOtp -and $stagingKeyEmbeddedInBundle) {
        Write-Warning "INTERNAL QA ONLY: staging OTP key is compiled into main.dart.js for x-staging-otp-key header validation. Rebuild with -Environment production before any public deployment."
    }

    if (-not $hasActiveEdge -or
        -not $hasDashboardMetrics -or
        $hasExecutableRenderUrl -or
        $hasExecutableDeprecatedSupaUrl -or
        $hasExecutableLocalhost5000 -or
        $hasServiceRoleJwt -or
        $hasDeprecatedRefJwt -or
        $hasPrivateKeyMaterial -or
        $stagingKeyForbiddenAndPresent) {
        Write-Error "ADMIN WEB BUNDLE VERIFICATION FAILED!"
        exit 1
    }
    Write-Host "Admin Web bundle verified cleanly at $outputDir"
} finally {
    Pop-Location
}
