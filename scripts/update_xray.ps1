param(
    [string]$Version = "latest",
    [switch]$CheckOnly,
    [switch]$Windows,
    [switch]$Android,
    [switch]$All,
    [switch]$WithGeo
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
$CoreDir = Join-Path $Root "core"
$CoreBuild = Join-Path $CoreDir "build"
$GeoDir = Join-Path $Root "assets\geo"

if (!$Windows -and !$Android -and !$All) {
    $Windows = $true
}
if ($All) {
    $Windows = $true
    $Android = $true
}

# Read current xray-core version from go.mod
$GoModPath = Join-Path $CoreDir "go.mod"
$CurrentModLine = Select-String -Path $GoModPath -Pattern "github\.com/xtls/xray-core\s+(v\S+)" | Select-Object -First 1
$CurrentVer = if ($CurrentModLine) { $CurrentModLine.Matches[0].Groups[1].Value } else { "unknown" }

$TargetVer = $Version
$ReleaseUrl = "https://github.com/XTLS/Xray-core/releases"

if ($Version -eq "latest") {
    Write-Host "==> Checking latest XTLS/Xray-core release on GitHub..."
    $Headers = @{ "User-Agent" = "FrierenVPN-Updater/1.0" }
    $Release = Invoke-RestMethod -Uri "https://api.github.com/repos/XTLS/Xray-core/releases/latest" -Headers $Headers -TimeoutSec 15
    $RawTag = [string]$Release.tag_name
    if ($Release.html_url) { $ReleaseUrl = [string]$Release.html_url }
    if (-not $RawTag) {
        throw "Could not resolve latest XTLS/Xray-core tag from GitHub."
    }
    # Xray-core release tags look like v26.3.27 while Go module tags are v1.260327.0 or match @latest.
    $TargetVer = "latest"
    Write-Host "    Current go.mod : $CurrentVer"
    Write-Host "    Latest GitHub  : $RawTag ($ReleaseUrl)"
} else {
    Write-Host "    Current go.mod : $CurrentVer"
    Write-Host "    Target version : $TargetVer"
}

if ($CheckOnly) {
    exit 0
}

Push-Location $CoreDir
try {
    Write-Host "==> Updating github.com/xtls/xray-core@$TargetVer ..."
    go get "github.com/xtls/xray-core@$TargetVer"
    go mod tidy

    $UpdatedModLine = Select-String -Path $GoModPath -Pattern "github\.com/xtls/xray-core\s+(v\S+)" | Select-Object -First 1
    $UpdatedVer = if ($UpdatedModLine) { $UpdatedModLine.Matches[0].Groups[1].Value } else { "unknown" }
    Write-Host "    xray-core module is now: $UpdatedVer"

    Write-Host "==> Verifying Go core (go vet & go test)..."
    go vet ./...
    go test ./...

    if ($Windows) {
        $Running = Get-Process -Name "frieren-service" -ErrorAction SilentlyContinue
        if ($Running) {
            Write-Host "==> Stopping running frieren-service.exe before replacing binary..."
            $Running | Stop-Process -Force -ErrorAction SilentlyContinue
            Start-Sleep -Milliseconds 400
        }
        & (Join-Path $PSScriptRoot "build_core.ps1") -Windows

        # Also update bundled Release runner directory if already built
        $ReleaseRunnerCore = Join-Path $Root "app\build\windows\x64\runner\Release\core"
        if (Test-Path $ReleaseRunnerCore) {
            Copy-Item (Join-Path $CoreBuild "frieren-service.exe") (Join-Path $ReleaseRunnerCore "frieren-service.exe") -Force
            Write-Host "    Updated Release runner copy: $ReleaseRunnerCore\frieren-service.exe"
        }
    }

    if ($Android) {
        & (Join-Path $PSScriptRoot "build_core.ps1") -Android
    }
}
finally {
    Pop-Location
}

if ($WithGeo) {
    New-Item -ItemType Directory -Force -Path $GeoDir | Out-Null
    Write-Host "==> Downloading latest geosite.dat and geoip.dat into $GeoDir ..."
    Invoke-WebRequest -Uri "https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/geosite.dat" -OutFile (Join-Path $GeoDir "geosite.dat") -UseBasicParsing
    Invoke-WebRequest -Uri "https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/geoip.dat" -OutFile (Join-Path $GeoDir "geoip.dat") -UseBasicParsing
}

Write-Host "==> Xray-core update & rebuild complete."
