param(
    [string]$StagingOtpAccessKey = '',
    [int]$WebPort = 5173,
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
        Write-Error "ABORT: Current Git branch is '$currentBranch'. Switch to 'staging' before launching Staging Web, or pass -AllowNonStagingBranch."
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

# 3. Write centralized staging_dart_defines.json & run Chrome directly against staging backend
Push-Location $frontendDir
try {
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

    Write-Host "Launching GS HEALTH Web in Chrome on http://localhost:$WebPort against https://dentaguru-backend-test.onrender.com/api/v1 ..."
    flutter run -d chrome --web-port $WebPort --dart-define-from-file=.dart_tool/staging_dart_defines.json
    exit $LASTEXITCODE
} finally {
    Pop-Location
}
