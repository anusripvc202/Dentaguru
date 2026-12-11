<#
.SYNOPSIS
    Builds the separate GS Health Admin Web Dashboard (Staging Only) into frontend/build/admin_web.
    Does NOT modify mobile Android/iOS builds, main.dart, or Production credentials.
#>
param(
    [string]$ApiUrl = "https://dentaguru-backend-test.onrender.com/api/v1",
    [string]$SupabaseUrl = "",
    [string]$SupabaseAnonKey = "",
    [switch]$IncludeStagingOtpKey
)

$ErrorActionPreference = "Stop"

$repoRoot = Resolve-Path (Join-Path $PSScriptRoot "..\..")
$backendEnvPath = Join-Path $repoRoot "backend\.env"
$frontendDir = Join-Path $repoRoot "frontend"
$outputDir = Join-Path $frontendDir "build\admin_web"

function Read-DotEnvValue([string]$path, [string]$key) {
    if (-not (Test-Path $path)) { return "" }
    $match = Select-String -Path $path -Pattern "^$([regex]::Escape($key))=(.+)$" | Select-Object -First 1
    if (-not $match) { return "" }
    return $match.Matches[0].Groups[1].Value.Trim().Trim('"').Trim("'")
}

if (-not $SupabaseUrl) {
    $SupabaseUrl = Read-DotEnvValue $backendEnvPath "SUPABASE_URL"
}
if (-not $SupabaseAnonKey) {
    $SupabaseAnonKey = Read-DotEnvValue $backendEnvPath "SUPABASE_ANON_KEY"
}

# Strict Staging isolation guard — NEVER allow Production Supabase in this build script
if ($SupabaseUrl -match "fommrwxpqzkcktweosgp" -or $ApiUrl -match "dentaguru-backend\.onrender\.com") {
    throw "SAFETY ABORT: Production Supabase or Production Render URL detected. This script is strictly for Staging only."
}
if ($SupabaseUrl -notmatch "ojinzcdldwugpnxrnjcq") {
    throw "SAFETY ABORT: SUPABASE_URL must reference Staging project ojinzcdldwugpnxrnjcq."
}
if (-not $SupabaseAnonKey) {
    throw "Missing Staging SUPABASE_ANON_KEY (never pass service_role key to frontend)."
}

$defines = @(
    "--dart-define=APP_ENV=staging",
    "--dart-define=TEST_API_URL=$ApiUrl",
    "--dart-define=TEST_SUPABASE_URL=$SupabaseUrl",
    "--dart-define=TEST_SUPABASE_ANON_KEY=$SupabaseAnonKey"
)

if ($IncludeStagingOtpKey) {
    $otpKey = Read-DotEnvValue $backendEnvPath "STAGING_OTP_ACCESS_KEY"
    if ($otpKey) {
        $defines += "--dart-define=STAGING_OTP_ACCESS_KEY=$otpKey"
    }
}

Write-Host "Building GS Health Admin Web Dashboard (Staging)..." -ForegroundColor Cyan
Write-Host "  Entry Point : lib/main_admin_web.dart"
Write-Host "  API Target  : $ApiUrl"
Write-Host "  Supabase Ref: ojinzcdldwugpnxrnjcq (anon key only; zero service_role)"
Write-Host "  Output Dir  : frontend/build/admin_web"

Push-Location $frontendDir
try {
    & flutter build web -t lib/main_admin_web.dart --release --output=build/admin_web @defines
    if ($LASTEXITCODE -ne 0) {
        throw "flutter build web failed with exit code $LASTEXITCODE"
    }

    # Add SPA fallback rewrite rule for Render Static Site / Netlify / Cloudflare Pages
    $redirectsPath = Join-Path $outputDir "_redirects"
    Set-Content -Path $redirectsPath -Value "/* /index.html 200" -Encoding ascii

    # Verify zero service_role key leaked into built bundle
    $serviceKey = Read-DotEnvValue $backendEnvPath "SUPABASE_SERVICE_ROLE_KEY"
    if ($serviceKey -and $serviceKey.Length -gt 20) {
        $leak = Select-String -Path (Join-Path $outputDir "*") -Pattern ([regex]::Escape($serviceKey)) -ErrorAction SilentlyContinue
        if ($leak) {
            throw "CRITICAL SECURITY CHECK FAILED: service_role key detected in web output!"
        }
    }

    Write-Host "Admin Web Staging build completed successfully: $outputDir" -ForegroundColor Green
} finally {
    Pop-Location
}
