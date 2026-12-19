param(
    [string]$Device = 'chrome',
    [string]$Target = 'lib/main.dart',
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$FlutterArgs
)

$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
$frontendDir = Join-Path $repoRoot 'frontend'
$definesPath = Join-Path $frontendDir '.dart_defines.local.json'

$extraDefineArgs = @()
if (Test-Path $definesPath) {
    $parsed = Get-Content -Path $definesPath -Raw | ConvertFrom-Json
    $sbUrl = ([string]$parsed.TEST_SUPABASE_URL).Trim().ToLowerInvariant()
    $sbKey = ([string]$parsed.TEST_SUPABASE_ANON_KEY).Trim()
    $apiUrl = ([string]$parsed.TEST_API_URL).Trim().ToLowerInvariant()

    if ($sbKey.StartsWith('<')) {
        Write-Error "Invalid placeholder TEST_SUPABASE_ANON_KEY in $definesPath."
        exit 1
    }
    if ($sbUrl -match 'fommrwxpqzkcktweosgp|ojinzcdldwugpnxrnjcq') {
        Write-Error "ABORT: Legacy Supabase project ref detected in $definesPath ($sbUrl). Use wskeaqayzyyuvuupeiis."
        exit 1
    }
    if ($apiUrl -match 'onrender\.com|dentaguru-backend|localhost:5000|127\.0\.0\.1:5000|10\.0\.2\.2:5000') {
        Write-Error "ABORT: Legacy Express/Render API URL detected in $definesPath ($apiUrl). Use Supabase Edge Functions."
        exit 1
    }
    $extraDefineArgs += "--dart-define-from-file=.dart_defines.local.json"
}

Push-Location $frontendDir
try {
    & flutter run -d $Device -t $Target @extraDefineArgs @FlutterArgs
    exit $LASTEXITCODE
} finally {
    Pop-Location
}
