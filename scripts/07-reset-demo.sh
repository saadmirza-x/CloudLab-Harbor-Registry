#!/usr/bin/env bash
# Reset the demo data so 05-demo.sh can be run again from a clean state.
# Removes ONLY this project's images/repositories (cloudlab-apps and
# cloudlab-mirror, plus local tags that start with localhost:9443/) and the
# app's Kubernetes deployment. Users, projects, robot accounts and policies
# created by 04-configure-harbor.sh are kept.
#
# The dockerhub-cache proxy-cache project is kept as it is: a cache is not demo
# data. For a multi-platform image (e.g. alpine:3.20) Harbor stores the tagged
# image list in the background (it waits up to 20 x 20 s for the parts) and also
# remembers that list in Redis for 7 days; while it is remembered, Harbor serves
# pulls from it and does not store the tag again. So emptying the cache also
# needs those Redis entries cleared - RESET_CACHE=1 does both:
#   RESET_CACHE=1 bash 07-reset-demo.sh
source "$(dirname "$0")/lib/common.sh"
require_root
load_secrets

log "Temporarily disabling tag immutability so release tags can be deleted"
APP_ID="$(hapi GET "/projects?name=cloudlab-apps" | jq -r '.[] | select(.name=="cloudlab-apps") | .project_id')"
RULES="$(hapi GET "/projects/${APP_ID}/immutabletagrules")"
for id in $(echo "${RULES}" | jq -r '.[].id'); do
  BODY="$(echo "${RULES}" | jq -c --argjson id "${id}" '.[] | select(.id==$id) | .disabled=true')"
  hapi_code PUT "/projects/${APP_ID}/immutabletagrules/${id}" "${BODY}" >/dev/null
done

log "Deleting repositories in this project's Harbor projects"
PROJECTS="cloudlab-apps cloudlab-mirror"
[[ "${RESET_CACHE:-0}" == "1" ]] && PROJECTS="${PROJECTS} dockerhub-cache"
for p in ${PROJECTS}; do
  for repo in $(hapi GET "/projects/${p}/repositories?page_size=100" | jq -r '.[].name'); do
    r="${repo#*/}"; r="${r//\//%252F}"
    echo "  delete ${repo}: HTTP $(hapi_code DELETE "/projects/${p}/repositories/${r}")"
  done
done

if [[ "${RESET_CACHE:-0}" == "1" ]]; then
  log "Clearing Harbor's remembered manifest lists for dockerhub-cache (Redis db 0)"
  for pattern in 'cache:manifestlist:dockerhub-cache/*' 'cache:trimmedmanifestlist:*'; do
    docker exec cloudlab-redis valkey-cli -n 0 --scan --pattern "${pattern}" \
      | while read -r key; do
          if [[ -n "${key}" ]]; then
            echo "  deleted $(docker exec cloudlab-redis valkey-cli -n 0 DEL "${key}") key: ${key:0:90}"
          fi
        done
  done
fi

log "Re-enabling tag immutability"
for id in $(echo "${RULES}" | jq -r '.[].id'); do
  BODY="$(echo "${RULES}" | jq -c --argjson id "${id}" '.[] | select(.id==$id) | .disabled=false')"
  hapi_code PUT "/projects/${APP_ID}/immutabletagrules/${id}" "${BODY}" >/dev/null
done
hapi GET "/projects/${APP_ID}/immutabletagrules" | jq -r '.[] | "  rule \(.id) enabled=\((.disabled // false) | not)"'

log "Removing the demo container and local image tags for ${REGISTRY}"
docker rm -f cloudlab-demo-webapp >/dev/null 2>&1 && ok "container removed" || ok "no demo container"
docker images --format '{{.Repository}}:{{.Tag}}' | { grep "^${REGISTRY}/" || true; } | xargs -r docker rmi -f >/dev/null
ok "local ${REGISTRY}/* tags removed"

# The app on Kubernetes runs images that were just deleted from Harbor, so its
# deployment is removed too; 09-kubernetes-setup.sh creates it again (fresh
# rollout history). The namespace, pull secret and CI account are kept.
if (prepare_kubeconfig) >/dev/null 2>&1 && kc get namespace "${KUBE_NAMESPACE}" >/dev/null 2>&1; then
  log "Removing the app's Kubernetes deployment (run 09-kubernetes-setup.sh to deploy it again)"
  kc -n "${KUBE_NAMESPACE}" delete deployment cloudlab-webapp --ignore-not-found | sed 's/^/      /'
fi
