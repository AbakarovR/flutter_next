$ErrorActionPreference = 'Stop'

# Work from the project root (parent of the installer folder).
Set-Location (Split-Path $PSScriptRoot -Parent)

# 1. Version from pubspec.yaml: "version: 0.1.1+2" -> "0.1.1"
$line = Select-String -Path pubspec.yaml -Pattern '^version:\s*(\d+\.\d+\.\d+)' |
    Select-Object -First 1
if (-not $line) { throw 'Version not found in pubspec.yaml' }
$version = $line.Matches[0].Groups[1].Value
Write-Host "Version: $version"

# 2. Find the Inno Setup compiler.
# Priority: ISCC_PATH environment variable, then any "Inno Setup*" folder.
$iscc = $null
if ($env:ISCC_PATH -and (Test-Path $env:ISCC_PATH)) { $iscc = $env:ISCC_PATH }
if (-not $iscc) {
    $roots = @(${env:ProgramFiles(x86)}, $env:ProgramFiles, "$env:LOCALAPPDATA\Programs")
    $iscc = $roots |
        Where-Object { $_ -and (Test-Path $_) } |
        ForEach-Object { Get-ChildItem -Path $_ -Directory -Filter 'Inno Setup*' -ErrorAction SilentlyContinue } |
        ForEach-Object { Join-Path $_.FullName 'ISCC.exe' } |
        Where-Object { Test-Path $_ } |
        Select-Object -First 1
}
if (-not $iscc) {
    throw 'ISCC.exe not found. Install Inno Setup or set the ISCC_PATH environment variable.'
}

# 3. Build the app.
flutter build windows --release
if ($LASTEXITCODE -ne 0) { throw 'flutter build failed' }

# 4. Build the installer.
$isccArgs = @("/DMyAppVersion=$version")
if ($env:OILPRO_PFX -and $env:OILPRO_PFX_PASSWORD) {
    $isccArgs += "/DSignEnabled=1"
    $isccArgs += "/Soilsign=signtool.exe sign /f `"$($env:OILPRO_PFX)`" /p `"$($env:OILPRO_PFX_PASSWORD)`" /fd sha256 /tr http://timestamp.digicert.com /td sha256 `$f"
} else {
    Write-Host 'Signing is not configured: the installer will be unsigned.'
}
& $iscc @isccArgs installer\oilpro.iss
if ($LASTEXITCODE -ne 0) { throw 'Inno Setup compile failed' }

Write-Host ""
Write-Host "Done: dist\OilPro-Setup-$version.exe"
