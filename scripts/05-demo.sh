#!/usr/bin/env bash
# Step 5 - end-to-end demonstration of everything Harbor does in this project.
#
#   1  build two versions of the sample app image
#   2  developer pushes v1.0.0  -> Harbor scans it automatically
#   3  CI robot account pushes hardened v1.1.0 -> scan + SBOM
#   4  role-based access: viewer can pull but NOT push
#   5  tag immutability: v1.0.0 cannot be overwritten
#   6  security gate: an image with CRITICAL vulnerabilities cannot be pulled
#   7  pull the app back from Harbor and run it
#   8  proxy cache: pull a Docker Hub image through Harbor
#   9  replication: copy traefik/whoami from Docker Hub into Harbor
#  10  audit log: who did what
#  11  summary of everything stored in Harbor
#
# Usage:  bash 05-demo.sh            (runs straight through)
#         DEMO_PAUSE=1 bash 05-demo.sh   (waits for Enter between steps - handy
#                                         while recording the video)
source "$(dirname "$0")/lib/common.sh"
require_root
load_secrets

PROJECT="cloudlab-apps"
APP_REPO="${REGISTRY}/${PROJECT}/cloudlab-webapp"
LEGACY_SRC="nginx:1.16.1-alpine"                 # old image with known CRITICAL CVEs
LEGACY_REPO="${REGISTRY}/${PROJECT}/legacy-nginx"
BASE_IMAGE="python:3.13-alpine"
CACHE_IMAGE="${REGISTRY}/dockerhub-cache/library/alpine:3.20"
ROBOT_FULL="robot\$${PROJECT}+ci-pipeline"
DEMO_CONTAINER="cloudlab-demo-webapp"

STEP=0
step() {
  STEP=$((STEP+1))
  printf '\n\033[1;35m################################################################\n'
  printf '#  STEP %s: %s\n' "${STEP}" "$*"
  printf '################################################################\033[0m\n'
  if [[ "${DEMO_PAUSE:-0}" == "1" ]]; then read -r -p "  (press Enter to run this step) " _; fi
}

login_as() {  # login_as user password
  echo "$2" | dk login "${REGISTRY}" -u "$1" --password-stdin 2>/dev/null | sed "s/^/  [$1] /"
}

wait_for_scan() {  # wait_for_scan repo-name reference
  # A scan normally takes seconds. When Trivy's vulnerability database is out of
  # date (Harbor idle for about a day), the next scan first downloads a new one,
  # which took 4.5 minutes on this network - so wait up to 10 minutes.
  local status="" i
  for i in $(seq 1 200); do
    status="$(hapi GET "/projects/${PROJECT}/repositories/$1/artifacts/$2?with_scan_overview=true" \
      | jq -r '(.scan_overview // {} | to_entries[0].value.scan_status) // "Pending"')"
    [[ "${status}" == "Success" || "${status}" == "Error" ]] && break
    (( i == 10 )) && echo "  still scanning - Trivy is probably downloading its updated vulnerability database (can take a few minutes)"
    sleep 3
  done
  echo "  scan status: ${status}"
}

scan_summary() {  # scan_summary repo-name reference
  hapi GET "/projects/${PROJECT}/repositories/$1/artifacts/$2?with_scan_overview=true&with_sbom_overview=true" \
    | jq -r '(.scan_overview // {} | to_entries[0].value) as $s |
        "  vulnerabilities : \($s.summary.total // 0) total, \($s.summary.fixable // 0) fixable",
        "  by severity     : \(($s.summary.summary // {}) | to_entries | map("\(.key)=\(.value)") | join(", ") | if .=="" then "none" else . end)",
        "  worst severity  : \($s.severity // "None")",
        "  SBOM            : \(.sbom_overview.scan_status // "not generated")"'
}

# ---------------------------------------------------------------------------
step "Build two versions of the sample web app"
docker pull -q "${BASE_IMAGE}" | sed 's/^/  base image: /'
cd "${REPO_DIR}/sample-app" || exit 1
dk build -q --provenance=false --build-arg APP_VERSION=1.0.0 --build-arg HARDEN=false \
  -t "${APP_REPO}:v1.0.0" . | sed 's/^/  v1.0.0 (first release)      : /'
dk build -q --provenance=false --build-arg APP_VERSION=1.1.0 --build-arg HARDEN=true \
  -t "${APP_REPO}:v1.1.0" -t "${APP_REPO}:latest" . | sed 's/^/  v1.1.0 (hardened, no pip)  : /'
cd - >/dev/null || exit 1

# ---------------------------------------------------------------------------
step "Developer pushes v1.0.0 - Harbor scans it automatically on arrival"
login_as cloud-developer "${DEV_PASSWORD}"
dk push -q "${APP_REPO}:v1.0.0" | sed 's/^/  pushed: /'
wait_for_scan cloudlab-webapp v1.0.0
scan_summary cloudlab-webapp v1.0.0
echo "  details:"
hapi GET "/projects/${PROJECT}/repositories/cloudlab-webapp/artifacts/v1.0.0/additions/vulnerabilities" \
  | jq -r '(to_entries[0].value.vulnerabilities // [])[] | "    \(.severity)\t\(.package) \(.version) -> fixed in \(.fix_version)  (\(.id))"'

# ---------------------------------------------------------------------------
step "CI pipeline (robot account) pushes the hardened v1.1.0"
login_as "${ROBOT_FULL}" "${ROBOT_SECRET}"
dk push -q "${APP_REPO}:v1.1.0" | sed 's/^/  pushed: /'
dk push -q "${APP_REPO}:latest" | sed 's/^/  pushed: /'
wait_for_scan cloudlab-webapp v1.1.0
sleep 5   # give the SBOM job a moment
scan_summary cloudlab-webapp v1.1.0

# ---------------------------------------------------------------------------
step "Role-based access control - the viewer can pull but cannot push"
login_as cloud-viewer "${VIEWER_PASSWORD}"
dk pull -q "${APP_REPO}:v1.1.0" | sed 's/^/  pull as viewer OK: /'
docker tag "${APP_REPO}:v1.1.0" "${APP_REPO}:viewer-attempt"
if OUT="$(dk push "${APP_REPO}:viewer-attempt" 2>&1)"; then
  echo "  UNEXPECTED: viewer was able to push"
else
  echo "  push as viewer DENIED (expected): $(echo "${OUT}" | tail -1)"
fi
docker rmi -f "${APP_REPO}:viewer-attempt" >/dev/null

# ---------------------------------------------------------------------------
step "Tag immutability - release tag v1.0.0 cannot be overwritten"
login_as cloud-developer "${DEV_PASSWORD}"
docker tag "${APP_REPO}:v1.1.0" "${APP_REPO}:v1.0.0"     # different content, same tag
if OUT="$(dk push "${APP_REPO}:v1.0.0" 2>&1)"; then
  echo "  UNEXPECTED: immutable tag was overwritten"
else
  echo "  overwrite REJECTED (expected): $(echo "${OUT}" | tail -1)"
fi

# ---------------------------------------------------------------------------
step "Security gate - an old image with CRITICAL vulnerabilities is blocked"
docker pull -q "${LEGACY_SRC}" | sed 's/^/  pulled from Docker Hub: /'
docker tag "${LEGACY_SRC}" "${LEGACY_REPO}:1.16.1"
# capture the whole output (piping into `head` could cut the push off early)
if PUSH_OUT="$(dk push -q "${LEGACY_REPO}:1.16.1" 2>&1)"; then
  echo "  pushed: ${LEGACY_REPO}:1.16.1"
else
  echo "  push did not complete: $(echo "${PUSH_OUT}" | tail -1)"
  echo "  (if this image is already in Harbor from an earlier run, run scripts/07-reset-demo.sh first)"
fi
wait_for_scan legacy-nginx 1.16.1
scan_summary legacy-nginx 1.16.1
docker rmi -f "${LEGACY_REPO}:1.16.1" >/dev/null
if OUT="$(dk pull "${LEGACY_REPO}:1.16.1" 2>&1)"; then
  echo "  UNEXPECTED: vulnerable image was pulled"
else
  echo "  docker pull BLOCKED (expected): $(echo "${OUT}" | grep -oE '[0-9]{3} Precondition Failed' | sed -n 1p)"
  echo "  Harbor's explanation (same request made directly to the registry API):"
  curl -sk -u "cloud-developer:${DEV_PASSWORD}" \
    -H 'Accept: application/vnd.oci.image.index.v1+json, application/vnd.docker.distribution.manifest.list.v2+json, application/vnd.docker.distribution.manifest.v2+json, application/vnd.oci.image.manifest.v1+json' \
    "${HARBOR_URL}/v2/${PROJECT}/legacy-nginx/manifests/1.16.1" \
    | jq -r '.errors[0] | "\(.code): \(.message)"' | fold -s -w 96 | sed 's/^/    /'
fi

# ---------------------------------------------------------------------------
step "Pull the app back from Harbor and run it"
docker rm -f "${DEMO_CONTAINER}" >/dev/null 2>&1 || true
docker rmi -f "${APP_REPO}:v1.1.0" >/dev/null 2>&1 || true
login_as cloud-viewer "${VIEWER_PASSWORD}"
dk pull -q "${APP_REPO}:v1.1.0" | sed 's/^/  pulled: /'
docker run -d --name "${DEMO_CONTAINER}" -p "${APP_PORT}:8000" --restart unless-stopped \
  "${APP_REPO}:v1.1.0" | cut -c1-12 | sed 's/^/  container started: /'
for _ in $(seq 1 20); do curl -fs "http://localhost:${APP_PORT}/health" >/dev/null && break; sleep 1; done
echo "  GET http://localhost:${APP_PORT}/api/info ->"
curl -s "http://localhost:${APP_PORT}/api/info" | sed 's/^/    /'; echo
echo "  Open http://localhost:${APP_PORT} in a browser to see the page."

# ---------------------------------------------------------------------------
step "Proxy cache - pull a Docker Hub image THROUGH Harbor"
dk pull -q "${CACHE_IMAGE}" | sed 's/^/  pulled via Harbor: /'
for _ in $(seq 1 20); do   # Harbor stores the cached copy a few seconds after the pull
  [[ "$(hapi GET "/projects/dockerhub-cache/repositories" | jq 'length')" -gt 0 ]] && break; sleep 2
done
hapi GET "/projects/dockerhub-cache/repositories" | jq -r '.[] | "  cached in Harbor: \(.name)  (artifacts=\(.artifact_count), pulls=\(.pull_count))"'
echo "  The next pull of this image is served from Harbor - no trip to Docker Hub needed."
echo "  (On the very first pull of a multi-platform image Harbor stores the tagged image list"
echo "   in the background, so the tag can take up to ~7 minutes to appear.)"

# ---------------------------------------------------------------------------
step "Replication - copy traefik/whoami:v1.12.0 from Docker Hub into cloudlab-mirror"
POLICY_ID="$(hapi GET "/replication/policies?page_size=100" | jq -r '.[] | select(.name=="mirror-whoami-from-dockerhub") | .id')"
echo "  replication execution started (HTTP $(hapi_code POST /replication/executions "{\"policy_id\": ${POLICY_ID}}"))"
for _ in $(seq 1 60); do
  EXEC="$(hapi GET "/replication/executions?policy_id=${POLICY_ID}&page_size=1")"
  STATUS="$(echo "${EXEC}" | jq -r '.[0].status')"
  [[ "${STATUS}" != "InProgress" ]] && break
  sleep 3
done
echo "${EXEC}" | jq -r '.[0] | "  replication \(.status): total=\(.total) succeed=\(.succeed) failed=\(.failed)"'
hapi GET "/projects/cloudlab-mirror/repositories" | jq -r '.[] | "  mirrored repository: \(.name)  (artifacts=\(.artifact_count))"'

# ---------------------------------------------------------------------------
step "Audit log - every push, pull and delete is recorded"
# Harbor 2.15 keeps audit events in the extended audit log (/auditlog-exts).
# Internal scanner robots are filtered out to keep the list readable.
hapi GET "/auditlog-exts?page_size=60" \
  | jq -r '[.[] | select(.username | test("Trivy|harbor-jobservice") | not)] | .[0:14][]
           | "  \(.op_time | sub("\\.[0-9]+Z$"; "Z"))  \(.username | .[0:34])  \(.operation)  \(.resource_type)  \(.resource | .[0:70])"'

# ---------------------------------------------------------------------------
step "Summary - what is stored in Harbor now"
for p in cloudlab-apps cloudlab-mirror dockerhub-cache; do
  hapi GET "/projects/${p}/repositories?page_size=50" | jq -r --arg p "$p" '.[] | "  \(.name)"' | while read -r repo; do
    r="${repo#*/}"; r="${r//\//%252F}"
    hapi GET "/projects/${p}/repositories/${r}/artifacts?with_tag=true&with_scan_overview=true&page_size=20" \
      | jq -r --arg repo "${repo}" '.[] | (.scan_overview // {} | to_entries[0].value) as $s |
          "  \($repo):\((.tags // [{name:"<untagged>"}]) | map(.name) | join(",")) | size \((.size/1048576*10|floor)/10) MB | vulns \($s.summary.total // "n/a") | worst \($s.severity // "n/a")"'
  done
done
printf '\n\033[1;32mDemo finished. Harbor UI: %s  |  App: http://localhost:%s\033[0m\n' "${HARBOR_URL}" "${APP_PORT}"
