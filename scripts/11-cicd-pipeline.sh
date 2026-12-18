#!/usr/bin/env bash
# Step 11 - CI/CD pipeline: test -> build -> push -> security gate -> deploy -> verify
#
# Usage:  bash scripts/11-cicd-pipeline.sh [VERSION] [--unsafe]
#   VERSION   version shown by the app after the deploy (default 1.2.0)
#   --unsafe  build WITHOUT the hardening step (like v1.0.0) to show that the
#             security gate stops a vulnerable build before it reaches users
#
# Every build gets a unique tag (VERSION-build.<UTC time>) and is deployed by
# its digest (sha256), so Kubernetes runs exactly the bytes Harbor scanned.
#
# Least privilege - the admin account is not used by any stage:
#   Harbor      robot$cloudlab-apps+ci-pipeline  push/pull/read/scan in one project
#   Kubernetes  ServiceAccount cloudlab/ci-deployer  may only update deployments
#               in the "cloudlab" namespace (created by 09-kubernetes-setup.sh)
source "$(dirname "$0")/lib/common.sh"
require_root
load_secrets

VERSION="1.2.0"; HARDEN="true"
for arg in "$@"; do
  case "${arg}" in
    --unsafe) HARDEN="false" ;;
    [0-9]*)   VERSION="${arg}" ;;
    *) die "unknown argument '${arg}' (usage: $0 [VERSION] [--unsafe])" ;;
  esac
done
[[ -f "${DEPLOYER_KUBECONFIG}" ]] || die "no CI/CD kubeconfig - run 09-kubernetes-setup.sh first"
[[ -n "${ROBOT_SECRET:-}" ]] || die "no CI robot secret - run 04-configure-harbor.sh first"

ROBOT_NAME='robot$cloudlab-apps+ci-pipeline'
BLOCK_SEVERITIES='["Critical","High"]'    # the gate fails on any of these
TAG="${VERSION}-build.$(date -u +%Y%m%d%H%M%S)"
PUSH_IMG="${REGISTRY}/${APP_IMAGE_REPO}:${TAG}"         # how this machine sees Harbor
K8S_IMG="${K8S_REGISTRY}/${APP_IMAGE_REPO}"            # how the cluster sees Harbor
ARTIFACT_API="/projects/cloudlab-apps/repositories/cloudlab-webapp/artifacts"
CI_DOCKER_CONFIG="${BASE_DIR}/ci-docker-client"        # robot login, kept apart from people
COMMIT="$(git -c safe.directory='*' -C "${REPO_DIR}" rev-parse --short HEAD 2>/dev/null || echo n/a)"

cdk()  { DOCKER_CONFIG="${CI_DOCKER_CONFIG}" docker "$@"; }
rapi() { curl -sk -u "${ROBOT_NAME}:${ROBOT_SECRET}" "${API}$1"; }      # Harbor API as the robot
dep()  { KUBECONFIG="${DEPLOYER_KUBECONFIG}" kubectl -n "${KUBE_NAMESPACE}" "$@"; }

# ----------------------------------------------------------- stage helpers
NAMES=(); RESULTS=(); TIMES=(); T0=0; PIPE_START=$(date +%s)
stage() { T0=$(date +%s); NAMES+=("$1"); log "[stage ${#NAMES[@]}/6] $1 - $2"; }
passed() { RESULTS+=("passed"); TIMES+=("$(( $(date +%s) - T0 ))s"); ok "$1"; }
summary() {
  local status="$1"
  printf '\n  %-16s %-9s %s\n' STAGE RESULT TIME
  for i in "${!NAMES[@]}"; do
    printf '  %-16s %-9s %s\n' "${NAMES[$i]}" "${RESULTS[$i]:-FAILED}" "${TIMES[$i]:-$(( $(date +%s) - T0 ))s}"
  done
  printf '\n  PIPELINE %s - build %s, commit %s, %ss in total\n' "${status}" "${TAG}" "${COMMIT}" "$(( $(date +%s) - PIPE_START ))"
}
fail() { warn "$1"; summary "FAILED"; exit 1; }

echo "  pipeline for cloudlab-webapp ${VERSION} (hardening: ${HARDEN}) - commit ${COMMIT}"
RUNNING_BEFORE="$(curl -s --max-time 3 "http://localhost:${K8S_APP_PORT}/api/info" | jq -r '.version' 2>/dev/null || echo unknown)"
echo "  version running on Kubernetes now: ${RUNNING_BEFORE}"

# ------------------------------------------------------------------ 1 test
stage "test" "syntax check + unit tests of the app"
( cd "${REPO_DIR}" && PYTHONDONTWRITEBYTECODE=1 python3 -m py_compile sample-app/app.py \
  && PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s sample-app 2>&1 | grep -E '^(Ran|OK|FAILED)' | sed 's/^/      /' ) \
  || fail "unit tests failed - nothing was built"
passed "unit tests passed"

# ----------------------------------------------------------------- 2 build
stage "build" "container image ${TAG} + smoke test"
mkdir -p "${CI_DOCKER_CONFIG}" && chmod 700 "${CI_DOCKER_CONFIG}"
cdk build -q --provenance=false --build-arg APP_VERSION="${VERSION}" --build-arg HARDEN="${HARDEN}" \
  -t "${PUSH_IMG}" "${REPO_DIR}/sample-app" >/dev/null || fail "docker build failed"
docker rm -f cloudlab-ci-smoke >/dev/null 2>&1 || true
docker run -d --name cloudlab-ci-smoke "${PUSH_IMG}" >/dev/null
SMOKE=""
for _ in $(seq 1 15); do
  SMOKE="$(docker exec cloudlab-ci-smoke wget -qO- http://127.0.0.1:8000/api/info 2>/dev/null | jq -r '.version' || true)"
  [[ -n "${SMOKE}" ]] && break; sleep 1
done
docker rm -f cloudlab-ci-smoke >/dev/null 2>&1 || true
[[ "${SMOKE}" == "${VERSION}" ]] || fail "smoke test failed (app answered '${SMOKE}')"
passed "image built; a test container answered with version ${SMOKE}"

# ------------------------------------------------------------------ 3 push
stage "push" "to Harbor as the CI robot account"
echo "${ROBOT_SECRET}" | cdk login "${REGISTRY}" -u "${ROBOT_NAME}" --password-stdin >/dev/null 2>&1 \
  || fail "robot login to Harbor failed"
cdk push -q "${PUSH_IMG}" >/dev/null || fail "push to Harbor failed"
DIGEST="$(rapi "${ARTIFACT_API}/${TAG}" | jq -r '.digest // empty')"
[[ "${DIGEST}" == sha256:* ]] || fail "pushed image not found in Harbor"
docker rmi "${PUSH_IMG}" >/dev/null 2>&1 || true
passed "pushed ${APP_IMAGE_REPO}:${TAG} (${DIGEST:0:19}...)"

# ------------------------------------------------------- 4 security gate
stage "security-gate" "wait for Harbor's Trivy scan, block Critical/High"
SCAN_STATUS=""
# usually seconds; up to 10 minutes when Trivy first downloads an updated database
for i in $(seq 1 300); do
  SCAN="$(rapi "${ARTIFACT_API}/${DIGEST}?with_scan_overview=true")"
  SCAN_STATUS="$(echo "${SCAN}" | jq -r '(.scan_overview // {} | to_entries[0].value.scan_status) // "Pending"')"
  [[ "${SCAN_STATUS}" == "Success" || "${SCAN_STATUS}" == "Error" ]] && break
  (( i == 15 )) && echo "      still scanning - Trivy is probably downloading its updated vulnerability database"
  sleep 2
done
[[ "${SCAN_STATUS}" == "Success" ]] || fail "scan did not finish (status ${SCAN_STATUS}) - not deploying"
echo "${SCAN}" | jq -r '(.scan_overview | to_entries[0].value.summary) as $s |
  "      vulnerabilities: \($s.total // 0) (\(($s.summary // {}) | to_entries | map("\(.key) \(.value)") | join(", ") | if .=="" then "none" else . end))"'
BLOCKING="$(echo "${SCAN}" | jq --argjson sev "${BLOCK_SEVERITIES}" \
  '[(.scan_overview | to_entries[0].value.summary.summary // {}) | to_entries[] | select(.key as $k | $sev | index($k)) | .value] | add // 0')"
if [[ "${BLOCKING}" -gt 0 ]]; then
  rapi "${ARTIFACT_API}/${DIGEST}/additions/vulnerabilities" \
    | jq -r --argjson sev "${BLOCK_SEVERITIES}" 'to_entries[0].value.vulnerabilities[] | select(.severity as $s | $sev | index($s))
       | "      \(.severity)\t\(.package) \(.version) -> fix: \(.fix_version // "none")  \(.id)"' 2>/dev/null | head -10 || true
  fail "security gate: ${BLOCKING} Critical/High vulnerabilities - deployment STOPPED; Kubernetes keeps running ${RUNNING_BEFORE}"
fi
passed "no Critical or High vulnerabilities - image approved for deployment"

# ---------------------------------------------------------------- 5 deploy
stage "deploy" "rolling update on Kubernetes as ci-deployer"
dep set image deployment/cloudlab-webapp "webapp=${K8S_IMG}@${DIGEST}" | sed 's/^/      /' \
  || fail "could not update the deployment"
dep annotate deployment/cloudlab-webapp --overwrite \
  kubernetes.io/change-cause="CI/CD ${TAG} (commit ${COMMIT})" >/dev/null
if ! dep rollout status deployment/cloudlab-webapp --timeout=180s | tail -1 | sed 's/^/      /'; then
  dep rollout undo deployment/cloudlab-webapp 2>/dev/null | sed 's/^/      /'
  fail "rollout did not complete - rolled back to the previous version"
fi
passed "rolling update finished (3 pods replaced one at a time)"

# ---------------------------------------------------------------- 6 verify
stage "verify" "the live app must report version ${VERSION}"
LIVE=""
for _ in $(seq 1 15); do
  LIVE="$(curl -s --max-time 3 "http://localhost:${K8S_APP_PORT}/api/info" | jq -r '.version' 2>/dev/null || true)"
  [[ "${LIVE}" == "${VERSION}" ]] && break; sleep 2
done
if [[ "${LIVE}" != "${VERSION}" ]]; then
  dep rollout undo deployment/cloudlab-webapp 2>/dev/null | sed 's/^/      /'
  fail "live app reports '${LIVE}', expected ${VERSION} - rolled back"
fi
ON_NEW="$(dep get pods -l app.kubernetes.io/name=cloudlab-webapp -o jsonpath='{range .items[*]}{.status.containerStatuses[0].imageID}{"\n"}{end}' | grep -c "${DIGEST}" || true)"
passed "http://localhost:${K8S_APP_PORT} serves version ${LIVE}; ${ON_NEW} pods run ${DIGEST:0:19}..."

summary "SUCCEEDED"
dep rollout history deployment/cloudlab-webapp | tail -4 | sed 's/^/  /'
