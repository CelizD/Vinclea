#!/usr/bin/env bash
set -euo pipefail

fixture_tls_dir="$(mktemp -d)"
fixture_provider="vinclea-ci-keycloak"
cleanup() {
  docker rm -f "$fixture_provider" >/dev/null 2>&1 || true
  rm -rf "$fixture_tls_dir"
}
trap cleanup EXIT

openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj '/CN=localhost' \
  -addext 'subjectAltName = DNS:localhost,IP:127.0.0.1' \
  -keyout "$fixture_tls_dir/key.pem" -out "$fixture_tls_dir/cert.pem" 2>/dev/null
chmod 644 "$fixture_tls_dir/key.pem"

docker run --detach --name "$fixture_provider" --publish 127.0.0.1:18443:8443 \
  --volume "$PWD/tests/integration/keycloak/realm.json:/opt/keycloak/data/import/vinclea-ci-realm.json:ro" \
  --volume "$fixture_tls_dir/cert.pem:/tmp/vinclea-ci-cert.pem:ro" \
  --volume "$fixture_tls_dir/key.pem:/tmp/vinclea-ci-key.pem:ro" \
  quay.io/keycloak/keycloak:26.8.2 start-dev --import-realm \
  --hostname=https://localhost:18443 \
  --https-certificate-file=/tmp/vinclea-ci-cert.pem --https-certificate-key-file=/tmp/vinclea-ci-key.pem

if ! curl --silent --show-error --fail --cacert "$fixture_tls_dir/cert.pem" \
  --retry 45 --retry-delay 2 --retry-all-errors --retry-max-time 110 --max-time 5 \
  https://localhost:18443/realms/vinclea-ci/.well-known/openid-configuration >/dev/null; then
  docker logs "$fixture_provider"
  exit 1
fi
node --test tests/integration/keycloak/operations.test.mjs
NODE_EXTRA_CA_CERTS="$fixture_tls_dir/cert.pem" OIDC_ISSUER="https://localhost:18443/realms/vinclea-ci" \
  node scripts/keycloak-operations.mjs check

NODE_EXTRA_CA_CERTS="$fixture_tls_dir/cert.pem" CI_TLS_CERT="$fixture_tls_dir/cert.pem" \
  CI_TLS_KEY="$fixture_tls_dir/key.pem" node --test tests/integration/keycloak/browser.test.mjs
