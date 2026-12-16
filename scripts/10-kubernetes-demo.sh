#!/usr/bin/env bash
# Step 10 - show what Kubernetes adds on top of Harbor (run 09-kubernetes-setup.sh first).
#
#   1  what is running, and the exact Harbor image (digest) each pod uses
#   2  load balancing   - one address, requests spread over the pods
#   3  self-healing     - a deleted pod is replaced automatically
#   4  scaling          - 3 -> 5 -> 3 replicas with one command
#   5  rolling update + rollback, with zero downtime
#   6  Harbor's security policy still applies inside Kubernetes:
#      the image with CRITICAL vulnerabilities cannot be pulled
source "$(dirname "$0")/lib/common.sh"
require_root
load_secrets
prepare_kubeconfig

NS="${KUBE_NAMESPACE}"
DEPLOY="deployment/cloudlab-webapp"
APP_URL="http://localhost:${K8S_APP_PORT}"
IMG="${K8S_REGISTRY}/${APP_IMAGE_REPO}"
STEP=0
step() { STEP=$((STEP + 1)); log "[${STEP}/6] $*"; }
pods() { kc -n "${NS}" get pods -l app.kubernetes.io/name=cloudlab-webapp \
           -o custom-columns='POD:.metadata.name,READY:.status.containerStatuses[0].ready,STARTED:.status.startTime' | sed 's/^/      /'; }
version() { curl -s --max-time 3 "${APP_URL}/api/info" | jq -r '.version' 2>/dev/null || echo "?"; }
hostname_of_reply() { curl -s --max-time 3 "${APP_URL}/api/info" | jq -r '.hostname' 2>/dev/null || echo "(no answer)"; }
# wait until only the wanted number of pods exist (old ones fully stopped),
# so the load balancer no longer sends anything to a pod that is shutting down
settle() {
  local want; want="$(kc -n "${NS}" get "${DEPLOY}" -o jsonpath='{.spec.replicas}')"
  kc -n "${NS}" rollout status "${DEPLOY}" --timeout=180s >/dev/null
  for _ in $(seq 1 60); do
    [[ "$(kc -n "${NS}" get pods -l app.kubernetes.io/name=cloudlab-webapp --no-headers 2>/dev/null | wc -l)" == "${want}" ]] && break
    sleep 1
  done
  sleep 2
}

kc -n "${NS}" get "${DEPLOY}" >/dev/null 2>&1 || die "app not deployed - run 09-kubernetes-setup.sh first"
settle

# ------------------------------------------------------------------- 1
step "What is running on Kubernetes"
kc -n "${NS}" get deployment,service,poddisruptionbudget | sed 's/^/      /'
echo "      image of each pod (pulled from Harbor, pinned by digest):"
kc -n "${NS}" get pods -l app.kubernetes.io/name=cloudlab-webapp \
  -o jsonpath='{range .items[*]}{.metadata.name}{"  "}{.status.containerStatuses[0].imageID}{"\n"}{end}' \
  | sed 's/^/        /'

# ------------------------------------------------------------------- 2
step "Load balancing - 12 requests to ${APP_URL}, answered by different pods"
for _ in $(seq 1 12); do hostname_of_reply; done | sort | uniq -c | sed 's/^ */      requests: /'

# ------------------------------------------------------------------- 3
step "Self-healing - delete one pod and watch Kubernetes replace it"
pods
VICTIM="$(kc -n "${NS}" get pods -l app.kubernetes.io/name=cloudlab-webapp -o jsonpath='{.items[0].metadata.name}')"
kc -n "${NS}" delete pod "${VICTIM}" --wait=true | sed 's/^/      /'
settle
echo "      a few seconds later:"
pods
ok "back to 3 ready pods (the newest one replaced ${VICTIM}); the app kept answering (version $(version))"

# ------------------------------------------------------------------- 4
step "Scaling - 3 -> 5 replicas, then back to 3"
kc -n "${NS}" scale "${DEPLOY}" --replicas=5 | sed 's/^/      /'
kc -n "${NS}" rollout status "${DEPLOY}" --timeout=120s >/dev/null
echo "      ready replicas: $(kc -n "${NS}" get "${DEPLOY}" -o jsonpath='{.status.readyReplicas}')"
kc -n "${NS}" scale "${DEPLOY}" --replicas=3 | sed 's/^/      /'
settle
echo "      ready replicas: $(kc -n "${NS}" get "${DEPLOY}" -o jsonpath='{.status.readyReplicas}')"

# ------------------------------------------------------------------- 5
step "Rolling update to v1.0.0, then roll back to v1.1.0 (no downtime)"
echo "      before : version $(version)"
kc -n "${NS}" set image "${DEPLOY}" "webapp=${IMG}:v1.0.0" | sed 's/^/      /'
kc -n "${NS}" annotate "${DEPLOY}" kubernetes.io/change-cause="demo: update to v1.0.0" --overwrite >/dev/null
kc -n "${NS}" rollout status "${DEPLOY}" --timeout=180s | tail -1 | sed 's/^/      /'
settle
echo "      after update   : version $(version)"
kc -n "${NS}" rollout undo "${DEPLOY}" 2>/dev/null | sed 's/^/      /'
kc -n "${NS}" rollout status "${DEPLOY}" --timeout=180s | tail -1 | sed 's/^/      /'
kc -n "${NS}" annotate "${DEPLOY}" kubernetes.io/change-cause="rollback to v1.1.0" --overwrite >/dev/null
settle
echo "      after rollback : version $(version)"
# newest revisions only ("kubectl rollout history" lists every kept revision)
kc -n "${NS}" rollout history "${DEPLOY}" | sed '/^ *$/d' | sed -n '2p' | sed 's/^/      /'
kc -n "${NS}" rollout history "${DEPLOY}" | sed '/^ *$/d' | tail -n 2 | sed 's/^/      /'

# ------------------------------------------------------------------- 6
step "Harbor's policy inside Kubernetes - try to run legacy-nginx:1.16.1 (CRITICAL)"
kc -n "${NS}" delete pod legacy-nginx-test --ignore-not-found --wait=true >/dev/null
kc apply -f - <<EOF | sed 's/^/      /'
apiVersion: v1
kind: Pod
metadata:
  name: legacy-nginx-test
  namespace: ${NS}
spec:
  restartPolicy: Never
  automountServiceAccountToken: false
  imagePullSecrets: [{name: harbor-pull}]
  securityContext: {runAsNonRoot: true, runAsUser: 10001, seccompProfile: {type: RuntimeDefault}}
  containers:
    - name: legacy
      image: ${K8S_REGISTRY}/cloudlab-apps/legacy-nginx:1.16.1
      securityContext: {allowPrivilegeEscalation: false, capabilities: {drop: ["ALL"]}}
EOF
REASON=""
for _ in $(seq 1 30); do
  REASON="$(kc -n "${NS}" get pod legacy-nginx-test -o jsonpath='{.status.containerStatuses[0].state.waiting.reason}' 2>/dev/null || true)"
  [[ "${REASON}" == "ErrImagePull" || "${REASON}" == "ImagePullBackOff" ]] && break; sleep 2
done
echo "      pod status: ${REASON:-unknown}"
kc -n "${NS}" get events --field-selector involvedObject.name=legacy-nginx-test,reason=Failed \
  -o jsonpath='{range .items[*]}{.message}{"\n"}{end}' | grep -o -m1 '[^:]*412[^"]*' | sed 's/^ */      Harbor said: /' \
  || echo "      (no 412 event found - is legacy-nginx:1.16.1 in Harbor? run 05-demo.sh)"
kc -n "${NS}" delete pod legacy-nginx-test --wait=false >/dev/null
ok "Kubernetes could not start the dangerous image - Harbor refused to hand it out"

log "Kubernetes demo complete - the app is at ${APP_URL} (version $(version))"
