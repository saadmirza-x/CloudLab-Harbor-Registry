#!/usr/bin/env bash
# Day-to-day management of THIS project's Harbor installation only.
#
#   bash 08-manage.sh status     show containers, health and the app on Kubernetes
#   bash 08-manage.sh stop       stop Harbor (data is kept)
#   bash 08-manage.sh start      start Harbor again
#   bash 08-manage.sh logs       last lines of each component's log file
#   bash 08-manage.sh uninstall  remove this project's containers, network and
#                                ${BASE_DIR} (asks for confirmation)
#
# Every command is scoped to compose project "${COMPOSE_PROJECT_NAME}" and
# containers named "${CONTAINER_PREFIX}*", so nothing else on the host is touched.
source "$(dirname "$0")/lib/common.sh"
require_root

compose() { docker compose -p "${COMPOSE_PROJECT_NAME}" -f "${HARBOR_DIR}/docker-compose.yml" "$@"; }

case "${1:-status}" in
  status)
    compose ps --format 'table {{.Name}}\t{{.Status}}\t{{.Ports}}'
    printf '\n  overall health: %s\n' "$(curl -sk "${API}/health" | jq -r '.status' 2>/dev/null || echo unreachable)"
    if (prepare_kubeconfig) >/dev/null 2>&1 && kc get namespace "${KUBE_NAMESPACE}" >/dev/null 2>&1; then
      printf '\n  Kubernetes (namespace %s):\n' "${KUBE_NAMESPACE}"
      kc -n "${KUBE_NAMESPACE}" get deployment,pods,service 2>/dev/null | sed 's/^/    /'
    fi
    ;;
  stop)
    log "Stopping Harbor (data in ${DATA_DIR} is kept)"
    docker stop cloudlab-demo-webapp >/dev/null 2>&1 || true
    compose stop
    ;;
  start)
    # Also the command to use after Docker Desktop (or the PC) restarts: Docker
    # then starts every container at once, and the ones that send their logs to
    # cloudlab-harbor-log (syslog, port 1524) stop with "Exited (128)" if it is
    # not listening yet. Docker does not retry them; "compose up" does.
    log "Starting Harbor"
    compose up -d
    docker start cloudlab-demo-webapp >/dev/null 2>&1 || true
    healthy=""
    for _ in $(seq 1 40); do
      [[ "$(curl -sk "${API}/health" | jq -r '.status' 2>/dev/null)" == "healthy" ]] && { healthy=1; break; }
      sleep 3
    done
    [[ -n "${healthy}" ]] || { warn "Harbor is not healthy yet - run: bash $0 status"; exit 1; }
    ok "Harbor is healthy: ${HARBOR_URL}"

    # App pods that tried to download their image while Harbor was down wait up
    # to 5 minutes before trying again: recreate those so they download it now.
    if (prepare_kubeconfig) >/dev/null 2>&1 && kc -n "${KUBE_NAMESPACE}" get deployment cloudlab-webapp >/dev/null 2>&1; then
      mapfile -t STUCK < <(kc -n "${KUBE_NAMESPACE}" get pods -l app.kubernetes.io/name=cloudlab-webapp \
        -o jsonpath='{range .items[?(@.status.containerStatuses[0].ready==false)]}{.metadata.name}{"\n"}{end}')
      if (( ${#STUCK[@]} )); then
        log "Recreating ${#STUCK[@]} Kubernetes pod(s) that could not download the image while Harbor was down"
        kc -n "${KUBE_NAMESPACE}" delete pod "${STUCK[@]}" --wait=false | sed 's/^/      /'
      fi
      if kc -n "${KUBE_NAMESPACE}" rollout status deployment/cloudlab-webapp --timeout=180s >/dev/null; then
        ok "app on Kubernetes is ready: http://localhost:${K8S_APP_PORT}"
      else
        warn "app on Kubernetes is not ready yet - run: bash $0 status"
      fi
    fi
    ;;
  logs)
    for f in "${LOG_DIR}"/*.log; do
      printf '\n\033[1;36m--- %s ---\033[0m\n' "$(basename "$f")"
      tail -n 5 "$f" | cut -c1-220
    done
    ;;
  uninstall)
    [[ "${BASE_DIR}" == "/opt/cloudlab-harbor" ]] || die "unexpected BASE_DIR '${BASE_DIR}' - refusing to delete"
    warn "This deletes this project's Harbor containers, network and ALL data in ${BASE_DIR},"
    warn "plus the '${KUBE_NAMESPACE}' namespace and the CA trust added to the Kubernetes node."
    read -r -p "  Type 'yes' to continue: " answer
    [[ "${answer}" == "yes" ]] || die "cancelled"
    if (prepare_kubeconfig) >/dev/null 2>&1; then
      kc delete namespace "${KUBE_NAMESPACE}" --ignore-not-found
      for NODE in $(kc get nodes -o jsonpath='{.items[*].metadata.name}'); do
        docker exec "${NODE}" rm -rf "/etc/containerd/certs.d/${K8S_REGISTRY}" 2>/dev/null || true
      done
    fi
    docker rm -f cloudlab-demo-webapp >/dev/null 2>&1 || true
    compose down
    rm -rf "${BASE_DIR}"
    rm -f "${LOCAL_CRED_FILE}"
    ok "removed. (Docker images goharbor/*:${HARBOR_VERSION} are kept; remove them with 'docker rmi' if you wish.)"
    ;;
  *)
    die "usage: $0 {status|stop|start|logs|uninstall}"
    ;;
esac
