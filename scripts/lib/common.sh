#!/usr/bin/env bash
# Shared settings for every script in this project.
# Everything here is deliberately UNIQUE (names, ports, folders) so this
# Harbor installation can live next to any other Harbor/Docker setup on the
# same machine without touching it.

set -euo pipefail

# ---- Versions -------------------------------------------------------------
export HARBOR_VERSION="v2.15.5"          # latest Harbor patch release (Nov 2026)

# ---- Names ----------------------------------------------------------------
export COMPOSE_PROJECT_NAME="cloudlab-harbor"   # docker compose project name
export CONTAINER_PREFIX="cloudlab-"             # every container gets this prefix

# ---- Folders (inside WSL Ubuntu / Linux host) ----------------------------
export BASE_DIR="/opt/cloudlab-harbor"
export DOWNLOAD_DIR="${BASE_DIR}/downloads"
export HARBOR_DIR="${BASE_DIR}/cloudlab-harbor"  # extracted installer lives here
export DATA_DIR="${BASE_DIR}/data"               # registry blobs, database, redis
export LOG_DIR="${BASE_DIR}/logs"                # Harbor component logs
export CERT_DIR="${BASE_DIR}/certs"              # TLS certificate + key
export SECRET_DIR="${BASE_DIR}/secrets"          # generated passwords (root only)
export SECRET_FILE="${SECRET_DIR}/credentials.env"
export DOCKER_CLIENT_CONFIG="${BASE_DIR}/docker-client"  # isolated docker login store

# ---- Network ports on the host --------------------------------------------
export HARBOR_HOSTNAME="localhost"
export HTTP_PORT="9080"     # redirects to HTTPS
export HTTPS_PORT="9443"    # Harbor web UI + registry API
export SYSLOG_PORT="1524"   # Harbor's internal log collector
export APP_PORT="9090"      # where the sample app runs after being pulled

export REGISTRY="${HARBOR_HOSTNAME}:${HTTPS_PORT}"
export HARBOR_URL="https://${REGISTRY}"
export API="${HARBOR_URL}/api/v2.0"

# ---- Kubernetes (the single-node cluster built into Docker Desktop) -------
export KUBE_CONTEXT="docker-desktop"            # never any other cluster
export KUBE_NAMESPACE="cloudlab"                # everything lives in this namespace
export KUBE_DIR="${BASE_DIR}/kube"
export KUBECONFIG_FILE="${KUBE_DIR}/admin.kubeconfig"     # docker-desktop context only
export DEPLOYER_KUBECONFIG="${KUBE_DIR}/deployer.kubeconfig"  # limited CI/CD account
# The Kubernetes node reaches this machine as host.docker.internal, so the
# cluster pulls from Harbor through that name (same Harbor, same port).
export K8S_REGISTRY="host.docker.internal:${HTTPS_PORT}"
export K8S_APP_PORT="9091"                       # LoadBalancer port of the app on Kubernetes
export APP_IMAGE_REPO="cloudlab-apps/cloudlab-webapp"

# ---- Repository folder (this git repo) ------------------------------------
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REPO_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
export REPO_DIR
export LOCAL_CRED_FILE="${REPO_DIR}/CREDENTIALS.local.txt"   # git-ignored

# ---- Helpers ----------------------------------------------------------------
log()  { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }
ok()   { printf '\033[1;32m  [OK]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m  [!!]\033[0m %s\n' "$*"; }
die()  { printf '\033[1;31m  [XX]\033[0m %s\n' "$*" >&2; exit 1; }

require_root() {
  [[ "$(id -u)" -eq 0 ]] || die "Run this script as root (e.g. 'sudo bash $0' or 'wsl -u root')."
}

load_secrets() {
  [[ -f "${SECRET_FILE}" ]] || die "No credentials found at ${SECRET_FILE}. Run 03-install-harbor.sh first."
  # shellcheck disable=SC1090
  source "${SECRET_FILE}"
}

# docker client that keeps its logins separate from any other project
dk() { DOCKER_CONFIG="${DOCKER_CLIENT_CONFIG}" docker "$@"; }

# kubectl locked to the Docker Desktop cluster through a private kubeconfig,
# so a command can never reach another cluster listed in ~/.kube/config
kc() { KUBECONFIG="${KUBECONFIG_FILE}" kubectl --context "${KUBE_CONTEXT}" "$@"; }

# Copy ONLY the docker-desktop context into KUBECONFIG_FILE. Docker Desktop
# writes it to the Windows user's ~/.kube/config (its API port can change
# after a restart, so this is refreshed every time).
prepare_kubeconfig() {
  command -v kubectl >/dev/null || die "kubectl not found (enable Docker Desktop's WSL integration)"
  local src="" c
  for c in "${KUBECONFIG_SOURCE:-}" "${HOME}/.kube/config" /mnt/c/Users/*/.kube/config; do
    if [[ -n "${c}" && -f "${c}" ]] && grep -qE "name: ${KUBE_CONTEXT}"$'\r'"?$" "${c}"; then src="${c}"; break; fi
  done
  [[ -n "${src}" ]] || die "No kubeconfig with context '${KUBE_CONTEXT}' found - turn on Kubernetes in Docker Desktop (Settings > Kubernetes)."
  mkdir -p "${KUBE_DIR}" && chmod 700 "${KUBE_DIR}"
  KUBECONFIG="${src}" kubectl config view --minify --flatten --context "${KUBE_CONTEXT}" > "${KUBECONFIG_FILE}"
  chmod 600 "${KUBECONFIG_FILE}"
  kc get --raw /readyz >/dev/null 2>&1 || die "Kubernetes API not reachable - is Kubernetes running in Docker Desktop?"
}

# Harbor REST API call as admin: hapi METHOD PATH [JSON_BODY]
hapi() {
  local method="$1" path="$2" body="${3:-}"
  if [[ -n "${body}" ]]; then
    curl -sk -u "admin:${HARBOR_ADMIN_PASSWORD}" -X "${method}" \
      -H "Content-Type: application/json" -d "${body}" "${API}${path}"
  else
    curl -sk -u "admin:${HARBOR_ADMIN_PASSWORD}" -X "${method}" "${API}${path}"
  fi
}

# Same as hapi but returns only the HTTP status code
hapi_code() {
  local method="$1" path="$2" body="${3:-}"
  if [[ -n "${body}" ]]; then
    curl -sk -o /dev/null -w '%{http_code}' -u "admin:${HARBOR_ADMIN_PASSWORD}" -X "${method}" \
      -H "Content-Type: application/json" -d "${body}" "${API}${path}"
  else
    curl -sk -o /dev/null -w '%{http_code}' -u "admin:${HARBOR_ADMIN_PASSWORD}" -X "${method}" "${API}${path}"
  fi
}
