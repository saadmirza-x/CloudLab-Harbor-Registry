#!/usr/bin/env bash
# Step 0 - check that the machine can run Harbor and that none of the
# names/ports/folders this project uses are already taken by something else.
source "$(dirname "$0")/lib/common.sh"

log "Checking required tools"
for t in docker curl jq openssl tar md5sum python3; do
  if command -v "$t" >/dev/null 2>&1; then ok "$t found"; else warn "$t missing"; MISSING=1; fi
done
docker compose version >/dev/null 2>&1 && ok "docker compose plugin: $(docker compose version --short)" || { warn "docker compose missing"; MISSING=1; }
docker info >/dev/null 2>&1 && ok "Docker engine reachable (server $(docker info --format '{{.ServerVersion}}'))" || die "Docker engine not reachable - start Docker Desktop / dockerd first."

log "Checking hardware (Harbor minimum: 2 CPU, 4 GB RAM, 40 GB disk)"
ok "CPUs: $(nproc)"
ok "RAM:  $(free -g | awk '/Mem:/{print $2}') GB visible to Linux"
ok "Disk free on /opt: $(df -h /opt | awk 'NR==2{print $4}')"

log "Checking that this project's names and ports are not used by anything else"
CONFLICT=0
for p in "${HTTP_PORT}" "${HTTPS_PORT}" "${SYSLOG_PORT}" "${APP_PORT}"; do
  OWNER="$(docker ps --format '{{.Names}} {{.Ports}}' | grep ":${p}->" | awk '{print $1}' | head -1 || true)"
  if [[ -z "${OWNER}" ]]; then
    ok "port ${p} is free"
  elif [[ "${OWNER}" == ${CONTAINER_PREFIX}* ]]; then
    ok "port ${p} is used by this project's own container (${OWNER})"
  else
    warn "port ${p} is already published by another container (${OWNER})"; CONFLICT=1
  fi
done
if docker ps -a --format '{{.Names}}' | grep -q "^${CONTAINER_PREFIX}"; then
  ok "containers with prefix '${CONTAINER_PREFIX}' already exist (this project is installed)"
else
  ok "no containers named '${CONTAINER_PREFIX}*' yet"
fi
if docker compose ls -a --format json | jq -e --arg n "${COMPOSE_PROJECT_NAME}" '.[] | select(.Name==$n)' >/dev/null 2>&1; then
  ok "compose project '${COMPOSE_PROJECT_NAME}' exists (this project is installed)"
else
  ok "compose project name '${COMPOSE_PROJECT_NAME}' is free"
fi

[[ "${MISSING:-0}" -eq 0 ]] || die "Install the missing tools listed above (apt-get install -y jq curl openssl)."
[[ "${CONFLICT}" -eq 0 ]] || die "Port conflict - change the ports in scripts/lib/common.sh."
log "All prerequisite checks passed"
