# Builds the Windows app, the portable zip and the Inno Setup installer.
# Needs: Flutter 3.47.9, Visual Studio 2022 Build Tools with
# "Desktop development with C++" (MSVC, Windows 10/11 SDK, CMake) and
# Inno Setup 6 for the installer step.
# Usage: powershell -ExecutionPolicy Bypass -File scripts\build_windows.ps1
$ErrorActionPreference = "Stop"

$root = Split-Path -Parent $PSScriptRoot
if ($env:FLUTTER_BIN) { $env:Path = "$env:FLUTTER_BIN;$env:Path" }

Push-Location (Join-Path $root "apps\windows")
try {
  flutter pub get
  flutter analyze --fatal-infos
  flutter build windows --release
} finally {
  Pop-Location
}

$dist = Join-Path $root "dist\windows"
New-Item -ItemType Directory -Force -Path $dist | Out-Null

$release = Join-Path $root "apps\windows\build\windows\x64\runner\Release"
if (-not (Test-Path $release)) {
  throw "Windows release build not found at $release"
}

Compress-Archive -Path "$release\*" -DestinationPath (Join-Path $dist "ZENIQ-Drive-Windows-Portable.zip") -Force

$iscc = "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe"
if (Test-Path $iscc) {
  & $iscc (Join-Path $root "installers\windows\zeniq_drive.iss")
  $setup = Join-Path $root "installers\windows\output\ZENIQ-Drive-Windows-Setup.exe"
  Copy-Item $setup (Join-Path $dist "ZENIQ-Drive-Windows-Setup.exe") -Force
} else {
  Write-Warning "Inno Setup 6 (ISCC.exe) was not found. Install it to build the installer."
}

Get-ChildItem $dist | Format-Table Name, Length
