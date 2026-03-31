#!/usr/bin/env bash
# verify-cert.sh — Post-renewal TLS and DNS verification for a domain
# Usage: scripts/verify-cert.sh '<json-dispatch-input>'
#
# Expects dispatch input JSON: {"domain": "example.com"}
# Writes verification output to data/scan-results/post-renewal/<domain>.txt

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

DISPATCH_INPUT="${1:-{}}"
DOMAIN=$(echo "$DISPATCH_INPUT" | python3 -c "import sys,json; d=json.load(sys.stdin); print(d.get('domain',''))")

if [ -z "$DOMAIN" ]; then
  echo "ERROR: No domain specified in dispatch input" >&2
  exit 1
fi

OUTPUT_DIR="$PROJECT_ROOT/data/scan-results/post-renewal"
mkdir -p "$OUTPUT_DIR"
OUTFILE="$OUTPUT_DIR/${DOMAIN}.txt"

echo "=== Post-Renewal Verification: $DOMAIN ==="
echo "Timestamp: $(date -u +"%Y-%m-%dT%H:%M:%SZ")"

{
  echo "=== VERIFICATION: $DOMAIN ==="
  echo "=== TIMESTAMP: $(date -u +"%Y-%m-%dT%H:%M:%SZ") ==="
  echo ""

  echo "=== CERT INFO (post-renewal) ==="
  openssl s_client \
      -connect "${DOMAIN}:443" \
      -servername "$DOMAIN" \
      -timeout 10 \
      </dev/null 2>&1 | \
      openssl x509 -noout -text -dates -serial -subject -issuer -ext subjectAltName 2>&1 \
      || echo "OPENSSL_CONNECT_FAILED"

  echo ""
  echo "=== EXPIRY CHECK ==="
  openssl s_client \
      -connect "${DOMAIN}:443" \
      -servername "$DOMAIN" \
      -timeout 10 \
      </dev/null 2>&1 | \
      openssl x509 -noout -checkend 0 2>&1 \
      || echo "CERT_EXPIRED_OR_UNREACHABLE"

  echo ""
  echo "=== DNS PROPAGATION ==="
  echo "A records:"
  dig +short A "$DOMAIN" 2>&1 || echo "DIG_FAILED"
  echo "CNAME:"
  dig +short CNAME "$DOMAIN" 2>&1 || echo "NO_CNAME"

  echo ""
  echo "=== HTTPS ENDPOINT CHECK ==="
  curl -sI --max-time 10 --location "https://${DOMAIN}" 2>&1 | head -20 \
      || echo "CURL_FAILED"

} > "$OUTFILE" 2>&1

echo "Verification output written to: $OUTFILE"
cat "$OUTFILE"
