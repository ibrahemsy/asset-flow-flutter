$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
$data = Join-Path $root "data"
$attachments = Join-Path $data "attachments"
New-Item -ItemType Directory -Force -Path $data, $attachments | Out-Null

# All durable service data remains inside this folder by default.
$env:ASSETFLOW_DB_PATH = Join-Path $data "asset-flow.db"
$env:ASSETFLOW_ATTACHMENTS_DIR = $attachments
$env:ASPNETCORE_URLS = "http://127.0.0.1:5080"
$env:ASPNETCORE_ENVIRONMENT = "Production"

$webOrigin = Read-Host "Flutter Web origin (example: https://assets.example.org; leave blank if Web runs on the same origin)"
if (![string]::IsNullOrWhiteSpace($webOrigin)) {
    $parsedOrigin = [Uri]::new($webOrigin.Trim())
    if ($parsedOrigin.Scheme -ne "https" -and $parsedOrigin.Scheme -ne "http") {
        throw "The Web origin must use HTTP or HTTPS."
    }
    if ($parsedOrigin.AbsolutePath -ne "/" -or $parsedOrigin.Query -or $parsedOrigin.Fragment) {
        throw "Enter only the origin, without a path, query or fragment."
    }
    $env:Cors__AllowedOrigins__0 = $parsedOrigin.GetLeftPart([System.UriPartial]::Authority)
} else {
    Remove-Item Env:Cors__AllowedOrigins__0 -ErrorAction SilentlyContinue
}

Write-Host "Asset Flow API will listen on http://localhost:5080"
Write-Host "SQLite database: $env:ASSETFLOW_DB_PATH"
Write-Host "Encrypted attachments: $env:ASSETFLOW_ATTACHMENTS_DIR"
Write-Host "Do not expose this HTTP endpoint to the public internet."
Write-Host "For production/internet use, place it behind HTTPS and configure Cors__AllowedOrigins__0."
Write-Host "Keep the entire data folder (database, JWT key and attachments) in backups."
Write-Host ""

$exe = Join-Path $root "AssetFlow.Api.exe"
if (!(Test-Path $exe)) { throw "AssetFlow.Api.exe was not found beside this script." }
& $exe
if ($LASTEXITCODE -ne 0) { throw "Asset Flow API exited with code $LASTEXITCODE." }
