#!/usr/bin/env bash
# Step 2 - create a private Certificate Authority (CA) and use it to sign an
# HTTPS certificate for Harbor. This follows the procedure in the official
# Harbor docs ("Configure HTTPS Access to Harbor").
#
#   ca.key / ca.crt          -> our own mini "certificate authority"
#   harbor.key / harbor.crt  -> the certificate Harbor's web server presents
#
# The certificate is valid for:
#   localhost, 127.0.0.1, ::1  - how this machine reaches Harbor
#   host.docker.internal       - how Docker Desktop's Kubernetes node reaches
#                                this machine (used in step 9)
# If an older certificate without host.docker.internal exists, it is re-signed
# with the same key and CA, so existing clients keep trusting it.
source "$(dirname "$0")/lib/common.sh"
require_root

mkdir -p "${CERT_DIR}"
cd "${CERT_DIR}" || exit 1

sign_server_cert() {
  cat > v3.ext <<EOF
authorityKeyIdentifier=keyid,issuer
basicConstraints=CA:FALSE
keyUsage = digitalSignature, nonRepudiation, keyEncipherment, dataEncipherment
extendedKeyUsage = serverAuth
subjectAltName = @alt_names

[alt_names]
DNS.1=${HARBOR_HOSTNAME}
DNS.2=host.docker.internal
IP.1=127.0.0.1
IP.2=::1
EOF
  log "Signing Harbor's certificate with our CA (valid 825 days)"
  openssl x509 -req -sha512 -days 825 -extfile v3.ext \
    -CA ca.crt -CAkey ca.key -CAcreateserial \
    -in harbor.csr -out harbor.crt 2>/dev/null
  chmod 600 ca.key harbor.key
  openssl verify -CAfile ca.crt harbor.crt
  ok "certificate details:"
  openssl x509 -in harbor.crt -noout -subject -issuer -enddate -ext subjectAltName | sed 's/^/      /'
}

if [[ -f harbor.crt && -f harbor.key && -f ca.key ]]; then
  if openssl x509 -in harbor.crt -noout -ext subjectAltName | grep -q 'DNS:host.docker.internal'; then
    ok "certificates already exist in ${CERT_DIR} - keeping them"
    openssl x509 -in harbor.crt -noout -subject -enddate -ext subjectAltName | sed 's/^/      /'
    exit 0
  fi
  log "Existing certificate has no 'host.docker.internal' name - re-signing it (same key, same CA)"
  [[ -f harbor.csr ]] || openssl req -sha512 -new \
    -subj "/O=CloudLab/OU=CE408L Cloud Computing Lab/CN=${HARBOR_HOSTNAME}" \
    -key harbor.key -out harbor.csr
  sign_server_cert
  exit 0
fi

log "Creating a private certificate authority (valid 10 years)"
openssl genrsa -out ca.key 4096 2>/dev/null
openssl req -x509 -new -nodes -sha512 -days 3650 \
  -subj "/O=CloudLab/OU=CE408L Cloud Computing Lab/CN=CloudLab Harbor Root CA" \
  -key ca.key -out ca.crt
ok "ca.crt created"

log "Creating Harbor's server key and certificate signing request"
openssl genrsa -out harbor.key 4096 2>/dev/null
openssl req -sha512 -new \
  -subj "/O=CloudLab/OU=CE408L Cloud Computing Lab/CN=${HARBOR_HOSTNAME}" \
  -key harbor.key -out harbor.csr

sign_server_cert
