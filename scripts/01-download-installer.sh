#!/usr/bin/env bash
# Step 1 - get the official Harbor online installer from GitHub,
# verify its MD5 checksum against the one published with the release,
# and unpack it into this project's own folder.
#
# If this Linux shell has no internet access (e.g. a WSL distro behind a
# restricted network), run scripts/01-download-installer.ps1 on Windows first;
# it places the same two files in <repo>/.downloads and this script uses them.
source "$(dirname "$0")/lib/common.sh"
require_root

RELEASE_URL="https://github.com/goharbor/harbor/releases/download/${HARBOR_VERSION}"
TARBALL="harbor-online-installer-${HARBOR_VERSION}.tgz"
STAGE="${REPO_DIR}/.downloads"

mkdir -p "${DOWNLOAD_DIR}" "${STAGE}"

if [[ -f "${STAGE}/${TARBALL}" && -f "${STAGE}/md5sum" ]]; then
  log "Using installer already downloaded to ${STAGE}"
else
  log "Downloading ${TARBALL} from the official goharbor/harbor GitHub release"
  curl -fsSL -o "${STAGE}/${TARBALL}" "${RELEASE_URL}/${TARBALL}" \
    || die "Download failed. Run scripts/01-download-installer.ps1 on Windows, then re-run this script."
  curl -fsSL -o "${STAGE}/md5sum" "${RELEASE_URL}/md5sum"
fi
cp "${STAGE}/${TARBALL}" "${STAGE}/md5sum" "${DOWNLOAD_DIR}/"
cd "${DOWNLOAD_DIR}" || exit 1
ok "installer size: $(du -h "${TARBALL}" | cut -f1)"

log "Verifying checksum"
EXPECTED="$(grep " ${TARBALL}\$" md5sum | awk '{print $1}')"
ACTUAL="$(md5sum "${TARBALL}" | awk '{print $1}')"
[[ -n "${EXPECTED}" ]] || die "no checksum for ${TARBALL} in the release md5sum file"
[[ "${EXPECTED}" == "${ACTUAL}" ]] || die "checksum mismatch (expected ${EXPECTED}, got ${ACTUAL})"
ok "MD5 matches the published release checksum: ${ACTUAL}"

log "Unpacking into ${HARBOR_DIR}"
TMP="$(mktemp -d)"
tar -xzf "${TARBALL}" -C "${TMP}"
rm -rf "${HARBOR_DIR}"
mv "${TMP}/harbor" "${HARBOR_DIR}"
rmdir "${TMP}"
ok "installer files:"
ls -1 "${HARBOR_DIR}" | sed 's/^/      /'
