#!/usr/bin/env bash
# Step 4 - configure Harbor through its REST API (no clicking needed).
# Running it again is safe: anything that already exists is kept.
#
# What gets created
#   Users     cloud-developer (can push + pull)   cloud-viewer (pull only)
#   Projects  cloudlab-apps    private, auto-scan on push, auto SBOM, blocks
#                              pulls of images with CRITICAL vulnerabilities,
#                              5 GB quota, immutable "v*" tags, retention policy
#             dockerhub-cache  proxy cache of Docker Hub
#             cloudlab-mirror  target of a replication rule from Docker Hub
#   Robot     robot$cloudlab-apps+ci-pipeline  (machine account for CI/CD)
#   Rule      replicate traefik/whoami:v1.12.0 from Docker Hub -> cloudlab-mirror
#   System    daily "scan all" + weekly garbage collection, only admins may
#             create projects, self-registration off
source "$(dirname "$0")/lib/common.sh"
require_root
load_secrets

APP_PROJECT="cloudlab-apps"
CACHE_PROJECT="dockerhub-cache"
MIRROR_PROJECT="cloudlab-mirror"
REGISTRY_NAME="docker-hub"

expect() {  # expect "description" actual_code allowed_codes...
  local what="$1" code="$2"; shift 2
  for c in "$@"; do [[ "${code}" == "${c}" ]] && { ok "${what} (HTTP ${code})"; return 0; }; done
  die "${what} failed (HTTP ${code})"
}
project_id() { hapi GET "/projects?name=$1&page_size=100" | jq -r --arg n "$1" '.[] | select(.name==$n) | .project_id'; }

# ------------------------------------------------------------------ users
log "Creating users"
add_secret() {  # add_secret VAR value  (only if missing)
  grep -q "^$1=" "${SECRET_FILE}" || echo "$1='$2'" >> "${SECRET_FILE}"
}
add_secret DEV_PASSWORD    "Dv$(openssl rand -hex 6)Q1"
add_secret VIEWER_PASSWORD "Vw$(openssl rand -hex 6)Z2"
load_secrets

create_user() {  # create_user name password "Real Name" "comment"
  local body
  body=$(jq -n --arg u "$1" --arg p "$2" --arg r "$3" --arg c "$4" \
    '{username:$u, password:$p, realname:$r, email:($u+"@cloudlab.local"), comment:$c}')
  expect "user $1" "$(hapi_code POST /users "${body}")" 201 409
}
# (Harbor allows at most 30 characters in the comment field)
create_user cloud-developer "${DEV_PASSWORD}"    "Cloud Developer" "Pushes and pulls app images"
create_user cloud-viewer    "${VIEWER_PASSWORD}" "Cloud Viewer"    "Pull-only (read) access"

# ------------------------------------------------- registry endpoint
log "Adding Docker Hub as a remote registry endpoint"
REG_ID="$(hapi GET /registries | jq -r --arg n "${REGISTRY_NAME}" '.[] | select(.name==$n) | .id')"
if [[ -z "${REG_ID}" ]]; then
  expect "registry endpoint ${REGISTRY_NAME}" "$(hapi_code POST /registries \
    '{"name":"docker-hub","type":"docker-hub","url":"https://hub.docker.com","insecure":false,"description":"Public Docker Hub"}')" 201
  REG_ID="$(hapi GET /registries | jq -r --arg n "${REGISTRY_NAME}" '.[] | select(.name==$n) | .id')"
else
  ok "registry endpoint ${REGISTRY_NAME} already exists"
fi
hapi GET "/registries/${REG_ID}" | jq -r '"      id=\(.id) type=\(.type) url=\(.url) status=\(.status)"'

# ------------------------------------------------------------ projects
log "Creating projects"
expect "project ${APP_PROJECT}" "$(hapi_code POST /projects "$(jq -n --arg n "${APP_PROJECT}" '{
  project_name: $n, public: false, storage_limit: 5368709120,
  metadata: {public:"false", auto_scan:"true", auto_sbom_generation:"true",
             prevent_vul:"true", severity:"critical"} }')")" 201 409
expect "project ${CACHE_PROJECT} (proxy cache)" "$(hapi_code POST /projects "$(jq -n --arg n "${CACHE_PROJECT}" --argjson r "${REG_ID}" '{
  project_name: $n, public: false, registry_id: $r, storage_limit: -1,
  metadata: {public:"false", auto_scan:"true"} }')")" 201 409
expect "project ${MIRROR_PROJECT}" "$(hapi_code POST /projects "$(jq -n --arg n "${MIRROR_PROJECT}" '{
  project_name: $n, public: false, storage_limit: -1,
  metadata: {public:"false", auto_scan:"true"} }')")" 201 409

APP_ID="$(project_id "${APP_PROJECT}")"
MIRROR_ID="$(project_id "${MIRROR_PROJECT}")"
CACHE_ID="$(project_id "${CACHE_PROJECT}")"
ok "project ids: ${APP_PROJECT}=${APP_ID} ${CACHE_PROJECT}=${CACHE_ID} ${MIRROR_PROJECT}=${MIRROR_ID}"

# ---------------------------------------------------------- membership
log "Giving users roles in projects (least privilege)"
add_member() {  # add_member project_id username role_id label
  expect "$2 -> $4 in project $1" "$(hapi_code POST "/projects/$1/members" \
    "$(jq -n --arg u "$2" --argjson r "$3" '{role_id:$r, member_user:{username:$u}}')")" 201 409
}
# role ids: 1 Project Admin, 4 Maintainer, 2 Developer, 3 Guest, 5 Limited Guest
add_member "${APP_ID}"    cloud-developer 2 "Developer"
add_member "${APP_ID}"    cloud-viewer    3 "Guest"
add_member "${MIRROR_ID}" cloud-developer 3 "Guest"
add_member "${CACHE_ID}"  cloud-developer 3 "Guest"
add_member "${CACHE_ID}"  cloud-viewer    3 "Guest"

# ------------------------------------------------- immutable tags rule
log "Tag immutability: tags starting with 'v' can never be overwritten"
if [[ "$(hapi GET "/projects/${APP_ID}/immutabletagrules" | jq 'length')" == "0" ]]; then
  expect "immutable rule v*" "$(hapi_code POST "/projects/${APP_ID}/immutabletagrules" '{
    "disabled": false, "action": "immutable", "template": "immutable_template",
    "tag_selectors": [{"kind":"doublestar","decoration":"matches","pattern":"v*"}],
    "scope_selectors": {"repository":[{"kind":"doublestar","decoration":"repoMatches","pattern":"**"}]}}')" 201
else
  ok "immutable rule already present"
fi

# ---------------------------------------------------- retention policy
log "Tag retention: keep the 5 most recently pushed artifacts per repository (runs weekly)"
RET_ID="$(hapi GET "/projects/${APP_ID}/metadatas/retention_id" | jq -r '.retention_id // empty')"
if [[ -z "${RET_ID}" ]]; then
  expect "retention policy" "$(hapi_code POST /retentions "$(jq -n --argjson pid "${APP_ID}" '{
    algorithm: "or",
    rules: [{disabled:false, action:"retain", template:"latestPushedK", params:{latestPushedK:5},
             tag_selectors:[{kind:"doublestar", decoration:"matches", pattern:"**"}],
             scope_selectors:{repository:[{kind:"doublestar", decoration:"repoMatches", pattern:"**"}]}}],
    trigger: {kind:"Schedule", settings:{cron:"0 0 0 * * 0"}},
    scope: {level:"project", ref:$pid} }')")" 201
else
  ok "retention policy already present (id ${RET_ID})"
fi

# --------------------------------------------------------- robot account
log "Robot account for CI/CD (push + pull on ${APP_PROJECT} only, expires in 30 days)"
ROBOT_FULL="robot\$${APP_PROJECT}+ci-pipeline"
# project-level robots only show up when the query names the level + project
OLD_ROBOT_ID="$(hapi GET "/robots?q=Level%3Dproject%2CProjectID%3D${APP_ID}&page_size=100" \
  | jq -r --arg n "${ROBOT_FULL}" '.[] | select(.name==$n) | .id')"
# push/pull images, read artifacts and their scan reports, start scans
ROBOT_PERMS="$(jq -n --arg ns "${APP_PROJECT}" '[{kind:"project", namespace:$ns, access:[
  {resource:"repository", action:"push"}, {resource:"repository", action:"pull"},
  {resource:"artifact", action:"read"},   {resource:"artifact-addition", action:"read"},
  {resource:"scan", action:"create"} ]}]')"
if [[ -n "${OLD_ROBOT_ID}" ]] && grep -q '^ROBOT_SECRET=' "${SECRET_FILE}"; then
  ok "robot ${ROBOT_FULL} already exists"
  # keep its secret, but make sure the permission list is current
  expect "robot permissions up to date" "$(hapi_code PUT "/robots/${OLD_ROBOT_ID}" \
    "$(hapi GET "/robots/${OLD_ROBOT_ID}" | jq --argjson p "${ROBOT_PERMS}" '.permissions = $p')")" 200
else
  [[ -n "${OLD_ROBOT_ID}" ]] && hapi_code DELETE "/robots/${OLD_ROBOT_ID}" >/dev/null
  RESP="$(hapi POST /robots "$(jq -n --argjson p "${ROBOT_PERMS}" '{
    name:"ci-pipeline", description:"Used by the CI/CD pipeline to push and pull images",
    duration:30, level:"project", disable:false, permissions:$p }')")"
  ROBOT_NAME="$(echo "${RESP}" | jq -r '.name')"
  ROBOT_SECRET="$(echo "${RESP}" | jq -r '.secret')"
  [[ "${ROBOT_NAME}" == "${ROBOT_FULL}" ]] || die "robot creation failed: ${RESP}"
  sed -i '/^ROBOT_SECRET=/d' "${SECRET_FILE}"
  echo "ROBOT_SECRET='${ROBOT_SECRET}'" >> "${SECRET_FILE}"
  ok "robot ${ROBOT_NAME} created (secret stored in ${SECRET_FILE})"
fi

# --------------------------------------------------- replication policy
# Note: Docker Hub only lets anonymous clients read the first page (100 repos)
# of a namespace listing, and Harbor's Docker Hub adapter lists the whole
# namespace. So we replicate from a small namespace (traefik, ~22 repos)
# rather than the huge "library" namespace.
log "Replication rule: copy traefik/whoami:v1.12.0 from Docker Hub into ${MIRROR_PROJECT}"
POLICY_NAME="mirror-whoami-from-dockerhub"
if hapi GET "/replication/policies?page_size=100" | jq -e --arg n "${POLICY_NAME}" '.[] | select(.name==$n)' >/dev/null; then
  ok "replication policy already present"
else
  expect "replication policy ${POLICY_NAME}" "$(hapi_code POST /replication/policies "$(jq -n \
    --arg n "${POLICY_NAME}" --arg ns "${MIRROR_PROJECT}" --argjson r "${REG_ID}" '{
    name:$n, description:"Pull-based replication of an official image from Docker Hub",
    src_registry:{id:$r}, dest_namespace:$ns, dest_namespace_replace_count:1,
    filters:[{type:"name", value:"traefik/whoami"}, {type:"tag", value:"v1.12.0"}],
    trigger:{type:"manual"}, deletion:false, override:true, enabled:true, speed:-1 }')")" 201
fi

# ------------------------------------------------------ system settings
log "System-wide settings"
expect "only admins can create projects, self-registration off" "$(hapi_code PUT /configurations \
  '{"project_creation_restriction":"adminonly","self_registration":false}')" 200
SCHED='{"schedule":{"type":"Daily","cron":"0 0 2 * * *"}}'
CODE="$(hapi_code POST /system/scanAll/schedule "${SCHED}")"
[[ "${CODE}" == "201" ]] || CODE="$(hapi_code PUT /system/scanAll/schedule "${SCHED}")"
expect "daily scan-all schedule (02:00)" "${CODE}" 200 201
GC='{"schedule":{"type":"Weekly","cron":"0 0 3 * * 0"},"parameters":{"delete_untagged":true,"workers":1}}'
CODE="$(hapi_code POST /system/gc/schedule "${GC}")"
[[ "${CODE}" == "201" ]] || CODE="$(hapi_code PUT /system/gc/schedule "${GC}")"
expect "weekly garbage-collection schedule (Sunday 03:00)" "${CODE}" 200 201

# ----------------------------------------- copy login details for the demo
load_secrets
cat >> "${LOCAL_CRED_FILE}" <<EOF

Developer   : cloud-developer / ${DEV_PASSWORD}
Viewer      : cloud-viewer / ${VIEWER_PASSWORD}
Robot (CI)  : ${ROBOT_FULL} / ${ROBOT_SECRET}
EOF
# keep the file free of duplicate blocks if the script runs twice
awk '!seen[$0]++' "${LOCAL_CRED_FILE}" > "${LOCAL_CRED_FILE}.tmp" && mv "${LOCAL_CRED_FILE}.tmp" "${LOCAL_CRED_FILE}"

log "Configuration complete"
hapi GET "/projects?page_size=50" | jq -r '.[] | "  project \(.name)  public=\(.metadata.public)  auto_scan=\(.metadata.auto_scan // "false")  prevent_vul=\(.metadata.prevent_vul // "false")  proxy_cache=\(.registry_id != null and .registry_id != 0)"'
