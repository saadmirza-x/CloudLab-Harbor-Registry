#!/usr/bin/env bash
# Reset the demo data so 05-demo.sh can be run again from a clean state.
# Removes ONLY this project's images/repositories (cloudlab-apps and
# cloudlab-mirror, plus local tags that start with localhost:9443/). Users,
# projects, robot account and policies created by 04-configure-harbor.sh are kept.
#
# The dockerhub-cache proxy-cache project is kept as it is: a cache is not demo
# data, and for multi-platform images Harbor stores the tagged image list only
# after ~7 minutes (20 checks x 20 s), so keeping it makes re-runs look complete.
# Use  RESET_CACHE=1 bash 07-reset-demo.sh  to empty the cache as well.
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

log "Re-enabling tag immutability"
for id in $(echo "${RULES}" | jq -r '.[].id'); do
  BODY="$(echo "${RULES}" | jq -c --argjson id "${id}" '.[] | select(.id==$id) | .disabled=false')"
  hapi_code PUT "/projects/${APP_ID}/immutabletagrules/${id}" "${BODY}" >/dev/null
done
hapi GET "/projects/${APP_ID}/immutabletagrules" | jq -r '.[] | "  rule \(.id) enabled=\((.disabled // false) | not)"'

log "Removing the demo container and local image tags for ${REGISTRY}"
docker rm -f cloudlab-demo-webapp >/dev/null 2>&1 && ok "container removed" || ok "no demo container"
docker images --format '{{.Repository}}:{{.Tag}}' | grep "^${REGISTRY}/" | xargs -r docker rmi -f >/dev/null
ok "local ${REGISTRY}/* tags removed"
