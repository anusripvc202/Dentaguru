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

if (-not (Test-Path $definesPath)) {
    Write-Error "Missing $definesPath. Copy frontend/dart_defines.edge.example.json to frontend/.dart_defines.local.json and fill in TEST_SUPABASE_ANON_KEY for wskeaqayzyyuvuupeiis."
    exit 1
}

$parsed = Get-Content -Path $definesPath -Raw | ConvertFrom-Json
$sbUrl = ([string]$parsed.TEST_SUPABASE_URL).Trim()
$sbKey = ([string]$parsed.TEST_SUPABASE_ANON_KEY).Trim()
if ([string]::IsNullOrWhiteSpace($sbUrl) -or [string]::IsNullOrWhiteSpace($sbKey) -or $sbKey.StartsWith('<')) {
    Write-Error "Invalid TEST_SUPABASE_URL or TEST_SUPABASE_ANON_KEY in $definesPath."
    exit 1
}
if ($sbUrl.ToLowerInvariant().Contains('fommrwxpqzkcktweosgp')) {
    Write-Error "ABORT: Debug run refuses to connect to production Supabase ($sbUrl)."
    exit 1
}

Push-Location $frontendDir
try {
    & flutter run -d $Device -t $Target --dart-define-from-file=.dart_defines.local.json @FlutterArgs
    exit $LASTEXITCODE
} finally {
    Pop-Location
}
