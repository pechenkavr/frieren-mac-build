param(
    [switch]$Android,
    [switch]$Windows,
    [switch]$All,
    [switch]$IncludeEmulator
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
        go build -ldflags="-s -w -H=windowsgui" -o (Join-Path $CoreBuild "frieren-service.exe") ./cmd/service
    }

    if ($Android) {
        if (-not $env:ANDROID_HOME -and (Test-Path "$env:LOCALAPPDATA\Android\Sdk")) {
            $env:ANDROID_HOME = "$env:LOCALAPPDATA\Android\Sdk"
        }
        if (-not $env:ANDROID_NDK_HOME -and $env:ANDROID_HOME -and (Test-Path "$env:ANDROID_HOME\ndk")) {
            $latestNdk = Get-ChildItem "$env:ANDROID_HOME\ndk" -Directory | Sort-Object Name -Descending | Select-Object -First 1
            if ($latestNdk) { $env:ANDROID_NDK_HOME = $latestNdk.FullName }
        }
        if (-not (Get-Command javac -ErrorAction SilentlyContinue)) {
            foreach ($jbrCand in @($env:JAVA_HOME, "D:\Android Studio\jbr", "C:\Program Files\Android\Android Studio\jbr")) {
                if ($jbrCand -and (Test-Path "$jbrCand\bin\javac.exe")) {
                    $env:JAVA_HOME = $jbrCand
                    $env:PATH = "$jbrCand\bin;$env:PATH"
                    break
                }
            }
        }
        $gpBin = Join-Path (go env GOPATH) "bin"
        if (Test-Path $gpBin) { $env:PATH = "$gpBin;$env:PATH" }

        New-Item -ItemType Directory -Force -Path $AndroidLibs | Out-Null
        $Targets = if ($IncludeEmulator) { "android/arm64,android/arm,android/amd64" } else { "android/arm64,android/arm" }
        Write-Host "==> Building Android gomobile AAR ($Targets, 16KB page-aligned)..."
        $env:CGO_LDFLAGS = "-Wl,-z,max-page-size=16384"
        gomobile bind -v -androidapi 21 "-target=$Targets" -o (Join-Path $AndroidLibs "libfrierencore.aar") ./cmd/mobile
        if ($LASTEXITCODE -ne 0) { throw "gomobile bind failed with exit code $LASTEXITCODE" }
    }
}
finally {
    Pop-Location
}

Write-Host "==> Core build complete."
