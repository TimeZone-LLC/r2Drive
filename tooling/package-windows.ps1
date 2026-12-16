$ErrorActionPreference = "Stop"
Set-Location (Join-Path $PSScriptRoot "..")
Push-Location apps/desktop
try {
    flutter build windows --release
    if ($LASTEXITCODE) { throw "Windows build failed" }
} finally {
    Pop-Location
}
$output = "apps/desktop/build/windows/x64/runner/Release"
python tooling/bundle.py $output
if ($LASTEXITCODE) { throw "rclone verification failed" }
Copy-Item LICENSE $output -Force
foreach ($file in @("r2drive.exe", "flutter_windows.dll", "data/app.so", "rclone.exe")) {
    if (-not (Test-Path "$output/$file" -PathType Leaf)) { throw "Missing $file" }
}
& "$output/rclone.exe" version
if ($LASTEXITCODE) { throw "Packaged rclone failed" }
$dist = if ($env:R2DRIVE_OUTPUT_DIR) { $env:R2DRIVE_OUTPUT_DIR } else { "dist" }
New-Item -ItemType Directory -Force -Path $dist | Out-Null
$zip = Join-Path $dist "r2Drive-Windows.zip"
Compress-Archive -Force -Path "$output/*" -DestinationPath $zip
$hash = (Get-FileHash -Algorithm SHA256 $zip).Hash.ToLowerInvariant()
"$hash  r2Drive-Windows.zip" | Set-Content -Encoding ascii -Path "$zip.sha256"
