param(
    [switch]$Android,
    [switch]$Windows,
    [switch]$All
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
$CoreDir = Join-Path $Root "core"
$AndroidLibs = Join-Path $Root "app\android\app\libs"
$CoreBuild = Join-Path $Root "core\build"

if ($All -or (!$Android -and !$Windows)) {
    $Android = $true
    $Windows = $true
}

Push-Location $CoreDir
try {
    Write-Host "==> Running go mod tidy..."
    go mod tidy

    if ($Windows) {
        New-Item -ItemType Directory -Force -Path $CoreBuild | Out-Null
        Write-Host "==> Building Windows core service (frieren-service.exe)..."
        $env:GOOS = "windows"
        $env:GOARCH = "amd64"
        go build -ldflags="-s -w" -o (Join-Path $CoreBuild "frieren-service.exe") ./cmd/service
    }

    if ($Android) {
        New-Item -ItemType Directory -Force -Path $AndroidLibs | Out-Null
        Write-Host "==> Building Android gomobile AAR (libfrierencore.aar)..."
        gomobile bind -v -androidapi 21 -target=android/arm64,android/armeabi-v7a -o (Join-Path $AndroidLibs "libfrierencore.aar") ./cmd/mobile
    }
}
finally {
    Pop-Location
}

Write-Host "==> Core build complete."
