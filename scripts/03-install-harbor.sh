#!/usr/bin/env bash
# Step 3 - configure and start Harbor.
#
#  a) generate strong random passwords (admin + database)
#  b) build harbor.yml from Harbor's own template (harbor.yml.tmpl)
#  c) run Harbor's official "prepare" container, which turns harbor.yml into
#     the config files + docker-compose.yml for every Harbor component
#  d) give every container a unique "cloudlab-" name and a unique log port,
#     so this installation can never collide with another Harbor on the host
#  e) start everything with docker compose and wait until Harbor is healthy
#
# NOTE: we call the prepare container directly instead of running the stock
# ./prepare or ./install.sh scripts. The stock prepare script moves
# /data/secretkey (a fixed, shared path) if it exists - that could disturb a
# different Harbor installation on the same machine. Our call only touches
# this project's own folders under ${BASE_DIR}.
source "$(dirname "$0")/lib/common.sh"
require_root

cd "${HARBOR_DIR}" || die "Installer not found - run 01-download-installer.sh first."
[[ -f "${CERT_DIR}/harbor.crt" ]] || die "Certificates not found - run 02-generate-certs.sh first."
mkdir -p "${DATA_DIR}" "${LOG_DIR}" "${SECRET_DIR}" "${DOCKER_CLIENT_CONFIG}"
chmod 700 "${SECRET_DIR}"

# ---------------------------------------------------------------- a) secrets
if [[ ! -f "${SECRET_FILE}" ]]; then
  log "Generating random passwords"
  # Harbor needs 8+ chars with upper case, lower case and a digit.
  ADMIN_PW="Cl$(openssl rand -hex 8)Hb7"
  DB_PW="Db$(openssl rand -hex 12)9"
  cat > "${SECRET_FILE}" <<EOF
HARBOR_ADMIN_PASSWORD='${ADMIN_PW}'
HARBOR_DB_PASSWORD='${DB_PW}'
EOF
  chmod 600 "${SECRET_FILE}"
  ok "passwords saved to ${SECRET_FILE} (root only)"
fi
load_secrets

# ------------------------------------------------------------ b) harbor.yml
log "Writing harbor.yml from Harbor's own template"
sed -e "s|^hostname: .*|hostname: ${HARBOR_HOSTNAME}|" \
    -e "/^http:/,/^https:/ s|^  port: 80$|  port: ${HTTP_PORT}|" \
    -e "/^https:/,/^#/ s|^  port: 443$|  port: ${HTTPS_PORT}|" \
    -e "s|^  certificate: .*|  certificate: ${CERT_DIR}/harbor.crt|" \
    -e "s|^  private_key: .*|  private_key: ${CERT_DIR}/harbor.key|" \
    -e "s|^harbor_admin_password: .*|harbor_admin_password: ${HARBOR_ADMIN_PASSWORD}|" \
    -e "/^database:/,/^data_volume:/ s|^  password: .*|  password: ${HARBOR_DB_PASSWORD}|" \
    -e "s|^data_volume: .*|data_volume: ${DATA_DIR}|" \
    -e "s|^    location: /var/log/harbor|    location: ${LOG_DIR}|" \
    harbor.yml.tmpl > harbor.yml
chmod 600 harbor.yml

# show the settings we changed (passwords hidden)
grep -nE '^hostname:|^  port:|^  certificate:|^  private_key:|^data_volume:|^    location:' harbor.yml | sed 's/^/      /'
grep -q "^  port: ${HTTPS_PORT}$" harbor.yml || die "HTTPS port was not set in harbor.yml"
grep -q "^data_volume: ${DATA_DIR}$" harbor.yml || die "data_volume was not set in harbor.yml"

# --------------------------------------------------------- c) prepare step
log "Running Harbor's official prepare container (${HARBOR_VERSION}) with Trivy scanner enabled"
rm -rf input && mkdir -p input && cp harbor.yml input/harbor.yml
docker run --rm \
  -v "${HARBOR_DIR}/input:/input" \
  -v "${DATA_DIR}:/data" \
  -v "${HARBOR_DIR}:/compose_location" \
  -v "${HARBOR_DIR}/common/config:/config" \
  -v /:/hostfs/ \
  --privileged \
  "goharbor/prepare:${HARBOR_VERSION}" prepare --with-trivy
rm -rf input
[[ -f docker-compose.yml ]] || die "prepare did not generate docker-compose.yml"
ok "configuration generated"

# --------------------------------------- d) make names and ports unique
log "Giving every container the '${CONTAINER_PREFIX}' prefix and log port ${SYSLOG_PORT}"
sed -i -E \
  -e "s|^( +container_name: )(.+)$|\1${CONTAINER_PREFIX}\2|" \
  -e "s|tcp://localhost:1514|tcp://localhost:${SYSLOG_PORT}|g" \
  -e "s|127\.0\.0\.1:1514:10514|127.0.0.1:${SYSLOG_PORT}:10514|g" \
  docker-compose.yml
# a second run must not add the prefix twice
sed -i -E "s|^( +container_name: )(${CONTAINER_PREFIX})+|\1${CONTAINER_PREFIX}|" docker-compose.yml
grep -c "container_name: ${CONTAINER_PREFIX}" docker-compose.yml | xargs -I{} printf '      %s containers renamed\n' {}
if grep -q '1514' docker-compose.yml; then die "default log port 1514 still present"; fi

# ------------------------------------------------------------- e) start
log "Starting Harbor (compose project '${COMPOSE_PROJECT_NAME}')"
docker compose -p "${COMPOSE_PROJECT_NAME}" -f docker-compose.yml up -d

log "Waiting for Harbor to report healthy"
for i in $(seq 1 60); do
  STATUS="$(curl -sk "${API}/health" | jq -r '.status' 2>/dev/null || true)"
  if [[ "${STATUS}" == "healthy" ]]; then ok "Harbor is healthy after ~$((i*5)) seconds"; break; fi
  sleep 5
done
[[ "${STATUS:-}" == "healthy" ]] || warn "Harbor not healthy yet - check: docker compose -p ${COMPOSE_PROJECT_NAME} ps"

docker compose -p "${COMPOSE_PROJECT_NAME}" ps --format 'table {{.Name}}\t{{.Status}}\t{{.Ports}}'

# credentials for the person running the demo (file is git-ignored)
cat > "${LOCAL_CRED_FILE}" <<EOF
CloudLab Harbor - local login details (DO NOT COMMIT - this file is git-ignored)
Web UI      : ${HARBOR_URL}
Admin user  : admin
Admin pass  : ${HARBOR_ADMIN_PASSWORD}
EOF
ok "login details written to CREDENTIALS.local.txt in the project folder"
