param(
    [string]$StagingOtpAccessKey = '',
    [int]$WebPort = 5173,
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
        Write-Error "ABORT: Current Git branch is '$currentBranch'. Switch to 'staging' before launching Staging Web, or pass -AllowNonStagingBranch."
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

# 3. Write centralized staging_dart_defines.json & run Chrome against Supabase Edge Functions
Push-Location $frontendDir
try {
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

    Write-Host "Launching GS HEALTH Web in Chrome on http://localhost:$WebPort against https://wskeaqayzyyuvuupeiis.supabase.co/functions/v1 ..."
    flutter run -d chrome --web-port $WebPort --dart-define-from-file=.dart_tool/staging_dart_defines.json
    exit $LASTEXITCODE
} finally {
    Pop-Location
}
