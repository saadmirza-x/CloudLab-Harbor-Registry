#!/usr/bin/env bash
# Health check - shows that every Harbor component is running and healthy,
# that HTTPS works, and that the registry API answers.
source "$(dirname "$0")/lib/common.sh"
load_secrets

log "Containers in compose project '${COMPOSE_PROJECT_NAME}'"
docker compose -p "${COMPOSE_PROJECT_NAME}" ps --format 'table {{.Name}}\t{{.Image}}\t{{.Status}}'

log "Harbor component health (GET /api/v2.0/health)"
curl -skf --max-time 10 -o /dev/null "${API}/health" \
  || die "Harbor is not answering on ${HARBOR_URL} - start it with: bash $(dirname "$0")/08-manage.sh start"
curl -sk "${API}/health" | jq -r '.status as $s | "  overall: \($s)", (.components[] | "  \(.name): \(.status)")'

log "System info (GET /api/v2.0/systeminfo)"
hapi GET /systeminfo | jq '{harbor_version, auth_mode, registry_url, external_url}'

log "HTTP is redirected to HTTPS"
curl -s -o /dev/null -w '  %{url_effective} -> HTTP %{http_code} redirect to %{redirect_url}\n' "http://${HARBOR_HOSTNAME}:${HTTP_PORT}/"

log "TLS certificate presented on port ${HTTPS_PORT}"
echo | openssl s_client -connect "${REGISTRY}" -servername "${HARBOR_HOSTNAME}" 2>/dev/null \
  | openssl x509 -noout -subject -issuer -enddate | sed 's/^/  /'
echo | openssl s_client -connect "${REGISTRY}" -CAfile "${CERT_DIR}/ca.crt" 2>/dev/null | grep -E 'Verify return code' | sed 's/^ */  /'

log "Docker Registry v2 API endpoint"
curl -sk -o /dev/null -w '  GET /v2/ without login -> %{http_code} (401 = login required, as expected)\n' "${HARBOR_URL}/v2/"

log "Scanner registered in Harbor"
hapi GET /scanners | jq -r '.[] | "  \(.name)  default=\(.is_default)  url=\(.url)"'
