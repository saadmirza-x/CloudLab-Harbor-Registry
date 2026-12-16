# Step 1 (Windows side) - download the official Harbor online installer and its
# published checksum file into this repo's .downloads folder (git-ignored).
# Used when the Linux/WSL shell has no direct internet access; the Linux
# script 01-download-installer.sh then verifies and unpacks these files.

$ErrorActionPreference = "Stop"
$HarborVersion = "v2.15.5"
$Tarball = "harbor-online-installer-$HarborVersion.tgz"
$ReleaseUrl = "https://github.com/goharbor/harbor/releases/download/$HarborVersion"

$RepoDir = Split-Path -Parent $PSScriptRoot
$Stage = Join-Path $RepoDir ".downloads"
New-Item -ItemType Directory -Force -Path $Stage | Out-Null

Write-Host "==> Downloading $Tarball from the official goharbor/harbor release"
Invoke-WebRequest -UseBasicParsing -Uri "$ReleaseUrl/$Tarball" -OutFile (Join-Path $Stage $Tarball)
Invoke-WebRequest -UseBasicParsing -Uri "$ReleaseUrl/md5sum" -OutFile (Join-Path $Stage "md5sum")
Write-Host "  [OK] saved to $Stage"
