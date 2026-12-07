<#
.SYNOPSIS
    Builds FrierenVPN App Windows x64 installer (.exe) locally and publishes it
    to media.frieren.lol:10000 (updates.frieren.lol) while preserving Android/Linux entries in versions.json.
    Compatible with both Windows PowerShell 5.1 and PowerShell 7+.
#>
param(
    [string]$Version = "1.0.36",
    [int]$BuildNumber = 100,
    [string]$HostIp = "media.frieren.lol",
    [int]$Port = 10000,
    [string]$User = "root",
    [string]$RemoteUpdatesPath = "/var/www/frieren-updates/updates",
    [string]$SshKey = "",
    [switch]$SkipBuild
)

$ErrorActionPreference = "Stop"
$Root = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path

function Convert-ToOrderedMap {
    param($InputObj)
    if ($null -eq $InputObj) { return $null }
    if ($InputObj -is [System.Collections.IDictionary]) {
        $map = [ordered]@{}
        foreach ($k in $InputObj.Keys) { $map[$k] = Convert-ToOrderedMap $InputObj[$k] }
        return $map
    }
    if ($InputObj -is [PSCustomObject]) {
        $map = [ordered]@{}
        foreach ($p in $InputObj.PSObject.Properties) { $map[$p.Name] = Convert-ToOrderedMap $p.Value }
        return $map
    }
    if ($InputObj -is [System.Collections.IEnumerable] -and -not ($InputObj -is [string])) {
        $arr = @()
        foreach ($item in $InputObj) { $arr += ,(Convert-ToOrderedMap $item) }
        return $arr
    }
    return $InputObj
}

# 1. Build Go core service + ensure wintun.dll & compile Inno Setup
$OutDir = Join-Path $Root "dist\windows"
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

if (-not $SkipBuild) {
    Push-Location (Join-Path $Root "core")
    New-Item -ItemType Directory -Force -Path "build" | Out-Null
    Write-Host "Building frieren-service.exe..." -ForegroundColor Cyan
    go mod tidy
    go build -ldflags="-s -w -H=windowsgui" -o "build\frieren-service.exe" ./cmd/service
    if ($LASTEXITCODE -ne 0) { throw "go build failed" }

    $WintunPath = Join-Path $Root "core\build\wintun.dll"
    if (-not (Test-Path $WintunPath)) {
        Write-Host "Downloading WinTUN x64 driver..." -ForegroundColor Cyan
        $ZipPath = Join-Path $Root "core\build\wintun.zip"
        Invoke-WebRequest -Uri "https://www.wintun.net/builds/wintun-0.14.1.zip" -OutFile $ZipPath
        Expand-Archive -Path $ZipPath -DestinationPath (Join-Path $Root "core\build\wintun_tmp") -Force
        Copy-Item (Join-Path $Root "core\build\wintun_tmp\wintun\bin\amd64\wintun.dll") $WintunPath -Force
        Remove-Item -Recurse -Force (Join-Path $Root "core\build\wintun_tmp"), $ZipPath
    }
    Pop-Location

    # 2. Build Flutter Windows release
    Push-Location (Join-Path $Root "app")
    Write-Host "Building Flutter Windows Release..." -ForegroundColor Cyan
    flutter pub get
    flutter build windows --release --build-name="$Version" --build-number="$BuildNumber"
    if ($LASTEXITCODE -ne 0) { throw "flutter build windows failed" }
    Pop-Location

    # 3. Compile Inno Setup installer (.exe)
    $Iscc = $null
    $IsccCmd = Get-Command iscc.exe -ErrorAction SilentlyContinue
    if ($IsccCmd) { $Iscc = $IsccCmd.Source }
    if (-not $Iscc) {
        $Candidates = @(
            (Join-Path $env:ProgramFiles "Inno Setup 6\ISCC.exe"),
            (Join-Path ${env:ProgramFiles(x86)} "Inno Setup 6\ISCC.exe"),
            (Join-Path $env:LOCALAPPDATA "Programs\Inno Setup 6\ISCC.exe"),
            "C:\Program Files\Inno Setup 6\ISCC.exe",
            "C:\Program Files (x86)\Inno Setup 6\ISCC.exe"
        )
        foreach ($c in $Candidates) {
            if ($c -and (Test-Path $c)) { $Iscc = $c; break }
        }
    }
    if (-not $Iscc) {
        $RegRoots = @(
            "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*",
            "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*",
            "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*"
        )
        foreach ($rp in $RegRoots) {
            $entry = Get-ItemProperty $rp -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -like "*Inno Setup*" -and $_.InstallLocation } | Select-Object -First 1
            if ($entry) {
                $tryExe = Join-Path $entry.InstallLocation "ISCC.exe"
                if (Test-Path $tryExe) { $Iscc = $tryExe; break }
            }
        }
    }
    if (-not $Iscc) {
        throw "Inno Setup (ISCC.exe) не найден. Установи одной командой: winget install -e --id JRSoftware.InnoSetup"
    }

    Write-Host "Compiling Windows installer (.exe)..." -ForegroundColor Cyan
    & $Iscc "/DMyAppVersion=$Version" "/O$OutDir" (Join-Path $Root "installer\windows\frieren_vpn.iss")
    if ($LASTEXITCODE -ne 0) { throw "ISCC compilation failed" }
}

$ExeFile = Get-ChildItem $OutDir -Filter "FrierenVPN-App-Setup-$Version-x64.exe" | Select-Object -First 1
if (-not $ExeFile) {
    throw "Собранный .exe установщик не найден в $OutDir"
}

$Sha256 = (Get-FileHash -Path $ExeFile.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
$SizeBytes = [int64]$ExeFile.Length
$RelArtifactPath = "files/windows/$Version/$($ExeFile.Name)"

# 4. Fetch & merge versions.json from server, then upload .exe + versions.json
$TmpManifest = Join-Path $OutDir "versions.json"
$BaseArgs = @("-o", "StrictHostKeyChecking=no", "-o", "ConnectTimeout=15")
if ($SshKey) { $BaseArgs += @("-i", $SshKey) }
$SshArgs = $BaseArgs + @("-p", "$Port")
$ScpArgs = $BaseArgs + @("-P", "$Port")

function Invoke-NetTool {
    param([string]$Tool, [string[]]$ToolArgs)
    $prev = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        & $Tool @ToolArgs 2>&1 | Out-Host
        return $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prev
    }
}

Write-Host "Fetching existing versions.json from ${User}@${HostIp}:${Port}..." -ForegroundColor Cyan
$fetchCode = Invoke-NetTool "scp" ($ScpArgs + @("${User}@${HostIp}:${RemoteUpdatesPath}/versions.json", $TmpManifest))
if ($fetchCode -ne 0 -or -not (Test-Path $TmpManifest)) {
    $Manifest = [ordered]@{
        schema = 1
        latest = [ordered]@{}
        min_supported = [ordered]@{}
        google_play_url = ""
        releases = @()
    }
} else {
    $rawObj = Get-Content $TmpManifest -Raw -Encoding UTF8 | ConvertFrom-Json
    $Manifest = Convert-ToOrderedMap $rawObj
}

if (-not $Manifest.Contains("latest") -or $null -eq $Manifest["latest"]) { $Manifest["latest"] = [ordered]@{} }
if (-not $Manifest.Contains("min_supported") -or $null -eq $Manifest["min_supported"]) { $Manifest["min_supported"] = [ordered]@{} }
$Manifest["latest"]["windows"] = $Version
if (-not $Manifest["min_supported"].Contains("windows")) {
    $Manifest["min_supported"]["windows"] = $Version
}

$WinArt = [ordered]@{
    path = $RelArtifactPath
    size = $SizeBytes
    sha256 = $Sha256
}

$ExistingRel = $null
$OtherRels = @()
$ExistingReleases = if ($Manifest["releases"]) { $Manifest["releases"] } else { @() }
foreach ($r in $ExistingReleases) {
    if ($r["version"] -eq $Version) { $ExistingRel = $r } else { $OtherRels += ,$r }
}

$MergedArtifacts = [ordered]@{}
if ($ExistingRel -and $ExistingRel["artifacts"]) {
    foreach ($k in $ExistingRel["artifacts"].Keys) {
        $val = $ExistingRel["artifacts"][$k]
        if ($val -and $val["size"] -gt 0) { $MergedArtifacts[$k] = $val }
    }
}
$MergedArtifacts["windows_installer"] = $WinArt

$NewRel = [ordered]@{
    version = $Version
    build = $BuildNumber
    released_at = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
    critical = $false
    changelog = [ordered]@{
        ru = "• Обновление FrierenVPN App ($Version)"
        en = "• FrierenVPN App update ($Version)"
    }
    artifacts = $MergedArtifacts
}

$AllRels = @($NewRel) + $OtherRels
if ($AllRels.Count -gt 8) { $AllRels = $AllRels[0..7] }
$Manifest["releases"] = $AllRels

$JsonText = ($Manifest | ConvertTo-Json -Depth 10) + "`n"
[System.IO.File]::WriteAllText($TmpManifest, $JsonText, [System.Text.UTF8Encoding]::new($false))

Write-Host "Uploading $($ExeFile.Name) & versions.json to server..." -ForegroundColor Cyan
$RemoteFileDir = "$RemoteUpdatesPath/files/windows/$Version"
if ((Invoke-NetTool "ssh" ($SshArgs + @("${User}@${HostIp}", "mkdir -p '$RemoteFileDir'"))) -ne 0) { throw "ssh mkdir failed" }
if ((Invoke-NetTool "scp" ($ScpArgs + @($ExeFile.FullName, "${User}@${HostIp}:${RemoteFileDir}/$($ExeFile.Name)"))) -ne 0) { throw "scp exe upload failed" }
if ((Invoke-NetTool "scp" ($ScpArgs + @($TmpManifest, "${User}@${HostIp}:${RemoteUpdatesPath}/versions.json"))) -ne 0) { throw "scp versions.json upload failed" }

Write-Host "Windows installer published successfully! ($RelArtifactPath, SHA256: $Sha256)" -ForegroundColor Green
