<#
.SYNOPSIS
    Builds the separate GS Health Admin Web Dashboard into frontend/build/admin_web
    using the SAME active Supabase project & Edge Functions as the Mobile App
    (https://wskeaqayzyyuvuupeiis.supabase.co).
    Delegates to scripts/build_admin_web.ps1 (no legacy Render or old Supabase refs).
#>
param(
    [ValidateSet('production', 'staging')]
    [string]$Environment = 'production',
    [switch]$Clean,
    [switch]$EnableStagingOnScreenOtp
)

$ErrorActionPreference = "Stop"

$repoRoot = Resolve-Path (Join-Path $PSScriptRoot "..\..")
$canonicalScript = Join-Path $repoRoot "scripts\build_admin_web.ps1"
$outputDir = Join-Path $repoRoot "frontend\build\admin_web"

if (-not (Test-Path $canonicalScript)) {
    throw "Canonical build script not found at $canonicalScript"
}

$params = @{
    Environment = $Environment
}
if ($Clean) { $params['Clean'] = $true }
if ($EnableStagingOnScreenOtp) { $params['EnableStagingOnScreenOtp'] = $true }

& $canonicalScript @params
if ($LASTEXITCODE -ne 0) {
    throw "Admin Web build failed with exit code $LASTEXITCODE"
}

# Add SPA fallback rewrite rule for Render Static Site / Netlify / Cloudflare Pages
$redirectsPath = Join-Path $outputDir "_redirects"
Set-Content -Path $redirectsPath -Value "/* /index.html 200" -Encoding ascii
Write-Host "Wrote SPA fallback rule: $redirectsPath" -ForegroundColor Green
