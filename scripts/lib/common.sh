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

# ---- Repository folder (this git repo) ------------------------------------
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export REPO_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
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
