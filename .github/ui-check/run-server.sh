#!/bin/bash
# Temporary: creates a throwaway localhost certificate and starts the synthetic Worker.
set -euo pipefail
cd "$(dirname "$0")/../.."
# wrangler watches every built file, and the default limit on macOS is 256.
ulimit -n 65536 2>/dev/null || ulimit -n 10240 2>/dev/null || true
echo "open files $(ulimit -n)"
export UI_WORK="${UI_WORK:-$PWD/work/ui-check}"
mkdir -p "$UI_WORK"
cat > "$UI_WORK/openssl.cnf" <<CNF
[req]
distinguished_name=dn
x509_extensions=ext
prompt=no
[dn]
CN=localhost
[ext]
subjectAltName=DNS:localhost,IP:127.0.0.1
extendedKeyUsage=serverAuth
basicConstraints=critical,CA:TRUE
keyUsage=critical,digitalSignature,keyEncipherment,keyCertSign
subjectKeyIdentifier=hash
CNF
openssl req -x509 -newkey rsa:2048 -nodes -days 30 -config "$UI_WORK/openssl.cnf" -keyout "$UI_WORK/key.pem" -out "$UI_WORK/cert.pem" 2>/dev/null
NODE_EXTRA_CA_CERTS="$UI_WORK/cert.pem" node .github/ui-check/server.mjs
