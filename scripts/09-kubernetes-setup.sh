#!/usr/bin/env bash
# Step 9 - run the sample app on Kubernetes, with Harbor as the image source.
#
# Uses the single-node Kubernetes cluster built into Docker Desktop (context
# "docker-desktop"). Everything goes into the namespace "cloudlab"; no other
# namespace or cluster is touched. Running it again is safe.
#
#   a) private kubeconfig that only contains the docker-desktop cluster
#   b) Harbor's certificate must also be valid for host.docker.internal, the
#      name the Kubernetes node uses to reach this machine
#   c) the node's container runtime (containerd) is told to trust our CA for
#      host.docker.internal:9443 - TLS stays fully verified, nothing "insecure"
#   d) pull-only Harbor robot account -> Kubernetes image pull secret
#   e) namespace, deployment (3 replicas), LoadBalancer service, disruption
#      budget and a limited "ci-deployer" account for the CI/CD pipeline
#   f) wait for the rollout and test the app at http://localhost:9091
source "$(dirname "$0")/lib/common.sh"
require_root
load_secrets
command -v jq >/dev/null || die "jq is required"

APP_PROJECT="cloudlab-apps"
K8S_DIR="${REPO_DIR}/k8s"

# ------------------------------------------------------------ a) kubeconfig
log "Connecting to Docker Desktop's Kubernetes (context '${KUBE_CONTEXT}' only)"
prepare_kubeconfig
kc get nodes -o wide | sed 's/^/      /'

# ------------------------------------------------- b) certificate name check
log "Making sure Harbor's certificate is valid for ${K8S_REGISTRY%%:*}"
bash "${REPO_DIR}/scripts/02-generate-certs.sh" >/dev/null
SERVED_CERT="${DATA_DIR}/secret/cert/server.crt"
if cmp -s "${CERT_DIR}/harbor.crt" "${SERVED_CERT}"; then
  ok "Harbor already serves the current certificate"
else
  install -o 10000 -g 10000 -m 600 "${CERT_DIR}/harbor.crt" "${SERVED_CERT}"
  docker restart cloudlab-nginx >/dev/null
  for _ in $(seq 1 30); do
    [[ "$(curl -sk -o /dev/null -w '%{http_code}' "${API}/ping")" == "200" ]] && break; sleep 2
  done
  ok "new certificate installed and Harbor's proxy restarted"
fi
openssl x509 -in "${SERVED_CERT}" -noout -ext subjectAltName | tail -1 | sed 's/^ */      names: /'

# ------------------------------------------------ c) trust on the K8s node(s)
log "Teaching each Kubernetes node to trust the CloudLab CA for ${K8S_REGISTRY}"
CERTS_D="/etc/containerd/certs.d/${K8S_REGISTRY}"
for NODE in $(kc get nodes -o jsonpath='{.items[*].metadata.name}'); do
  docker exec "${NODE}" true 2>/dev/null \
    || die "cannot reach node container '${NODE}' (this script expects Docker Desktop's kind-based cluster)"
  docker exec "${NODE}" mkdir -p "${CERTS_D}"
  docker exec -i "${NODE}" sh -c "cat > '${CERTS_D}/ca.crt'" < "${CERT_DIR}/ca.crt"
  docker exec -i "${NODE}" sh -c "cat > '${CERTS_D}/hosts.toml'" <<EOF
server = "https://${K8S_REGISTRY}"

[host."https://${K8S_REGISTRY}"]
  capabilities = ["pull", "resolve"]
  ca = "${CERTS_D}/ca.crt"
EOF
  CODE="$(docker exec "${NODE}" curl -s -o /dev/null -w '%{http_code}' \
          --cacert "${CERTS_D}/ca.crt" "https://${K8S_REGISTRY}/v2/")"
  [[ "${CODE}" == "401" ]] || die "node ${NODE} cannot reach Harbor over verified TLS (HTTP ${CODE})"
  ok "${NODE}: verified HTTPS to Harbor works (registry answered 401 = login required)"
done

# --------------------------------------------- d) pull-only robot account
log "Pull-only robot account for Kubernetes (project ${APP_PROJECT})"
APP_ID="$(hapi GET "/projects?name=${APP_PROJECT}&page_size=100" | jq -r --arg n "${APP_PROJECT}" '.[] | select(.name==$n) | .project_id')"
[[ -n "${APP_ID}" ]] || die "project ${APP_PROJECT} not found - run 04-configure-harbor.sh first"
PULL_ROBOT="robot\$${APP_PROJECT}+k8s-puller"
OLD_ID="$(hapi GET "/robots?q=Level%3Dproject%2CProjectID%3D${APP_ID}&page_size=100" \
  | jq -r --arg n "${PULL_ROBOT}" '.[] | select(.name==$n) | .id')"
if [[ -n "${OLD_ID}" ]] && grep -q '^K8S_PULL_SECRET=' "${SECRET_FILE}"; then
  ok "robot ${PULL_ROBOT} already exists"
else
  [[ -n "${OLD_ID}" ]] && hapi_code DELETE "/robots/${OLD_ID}" >/dev/null
  RESP="$(hapi POST /robots "$(jq -n --arg ns "${APP_PROJECT}" '{
    name:"k8s-puller", description:"Kubernetes image pulls (read only)",
    duration:30, level:"project", disable:false,
    permissions:[{kind:"project", namespace:$ns, access:[{resource:"repository", action:"pull"}]}] }')")"
  [[ "$(echo "${RESP}" | jq -r '.name')" == "${PULL_ROBOT}" ]] || die "robot creation failed: ${RESP}"
  sed -i '/^K8S_PULL_SECRET=/d' "${SECRET_FILE}"
  echo "K8S_PULL_SECRET='$(echo "${RESP}" | jq -r '.secret')'" >> "${SECRET_FILE}"
  ok "robot ${PULL_ROBOT} created (pull only, expires in 30 days)"
fi
load_secrets

# ------------------------------------------------------- e) apply manifests
log "Applying the Kubernetes manifests in k8s/"
kc apply -f "${K8S_DIR}/00-namespace.yaml" | sed 's/^/      /'
kc -n "${KUBE_NAMESPACE}" create secret docker-registry harbor-pull \
  --docker-server="${K8S_REGISTRY}" --docker-username="${PULL_ROBOT}" \
  --docker-password="${K8S_PULL_SECRET}" --dry-run=client -o yaml | kc apply -f - | sed 's/^/      /'
kc apply -f "${K8S_DIR}/" | sed 's/^/      /'

# limited kubeconfig for the CI/CD pipeline (token valid 7 days)
TOKEN="$(kc -n "${KUBE_NAMESPACE}" create token ci-deployer --duration=168h)"
SERVER="$(kc config view --minify --raw -o jsonpath='{.clusters[0].cluster.server}')"
CA_DATA="$(kc config view --minify --raw -o jsonpath='{.clusters[0].cluster.certificate-authority-data}')"
cat > "${DEPLOYER_KUBECONFIG}" <<EOF
apiVersion: v1
kind: Config
clusters:
- name: docker-desktop
  cluster:
    server: ${SERVER}
    certificate-authority-data: ${CA_DATA}
users:
- name: ci-deployer
  user:
    token: ${TOKEN}
contexts:
- name: ci-deployer@docker-desktop
  context:
    cluster: docker-desktop
    user: ci-deployer
    namespace: ${KUBE_NAMESPACE}
current-context: ci-deployer@docker-desktop
EOF
chmod 600 "${DEPLOYER_KUBECONFIG}"
dep() { KUBECONFIG="${DEPLOYER_KUBECONFIG}" kubectl "$@"; }
ok "ci-deployer may patch deployments: $(dep auth can-i patch deployments -n "${KUBE_NAMESPACE}")"
ok "ci-deployer may read secrets:      $(dep auth can-i get secrets -n "${KUBE_NAMESPACE}" || true)"
ok "ci-deployer may touch kube-system: $(dep auth can-i get pods -n kube-system || true)"

# ------------------------------------------------------- f) rollout + test
log "Waiting for 3 pods to pull the image from Harbor and become ready"
if ! kc -n "${KUBE_NAMESPACE}" rollout status deployment/cloudlab-webapp --timeout=180s; then
  kc -n "${KUBE_NAMESPACE}" get events --sort-by=.lastTimestamp | tail -15
  die "rollout did not finish"
fi
kc -n "${KUBE_NAMESPACE}" get pods -o wide | sed 's/^/      /'
kc -n "${KUBE_NAMESPACE}" get svc cloudlab-webapp | sed 's/^/      /'

for _ in $(seq 1 20); do
  INFO="$(curl -s --max-time 3 "http://localhost:${K8S_APP_PORT}/api/info" || true)"
  [[ -n "${INFO}" ]] && break; sleep 2
done
if [[ -n "${INFO}" ]]; then
  ok "app on Kubernetes answers at http://localhost:${K8S_APP_PORT} -> $(echo "${INFO}" | jq -c '{version, hostname}')"
else
  warn "http://localhost:${K8S_APP_PORT} did not answer yet; try: kubectl -n ${KUBE_NAMESPACE} port-forward svc/cloudlab-webapp ${K8S_APP_PORT}:${K8S_APP_PORT}"
fi
