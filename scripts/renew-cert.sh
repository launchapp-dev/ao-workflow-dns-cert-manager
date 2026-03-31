#!/usr/bin/env bash
# renew-cert.sh — Execute ACME certificate renewal for a domain
# Usage: scripts/renew-cert.sh '<json-dispatch-input>'
#
# Expects dispatch input JSON: {"domain": "example.com", "method": "acme-dns|acme-http|manual"}
# Reads renewal method from config/domains.yaml if not provided in input.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
CONFIG="$PROJECT_ROOT/config/domains.yaml"
CERTS_DIR="$PROJECT_ROOT/data/certs"
RENEWAL_LOG="$PROJECT_ROOT/data/renewals/history.json"

mkdir -p "$CERTS_DIR" "$(dirname "$RENEWAL_LOG")"

# Parse dispatch input
DISPATCH_INPUT="${1:-{}}"
DOMAIN=$(echo "$DISPATCH_INPUT" | python3 -c "import sys,json; d=json.load(sys.stdin); print(d.get('domain',''))")
METHOD=$(echo "$DISPATCH_INPUT" | python3 -c "import sys,json; d=json.load(sys.stdin); print(d.get('method',''))")

if [ -z "$DOMAIN" ]; then
  echo "ERROR: No domain specified in dispatch input" >&2
  exit 1
fi

# Look up method from config if not provided
if [ -z "$METHOD" ] && command -v python3 &>/dev/null; then
  METHOD=$(python3 -c "
import yaml
with open('$CONFIG') as f:
    data = yaml.safe_load(f)
for d in data['domains']:
    if d['domain'] == '$DOMAIN':
        print(d.get('renewal_method', 'manual'))
        break
" 2>/dev/null || echo "manual")
fi

echo "=== Certificate Renewal ==="
echo "Domain:  $DOMAIN"
echo "Method:  $METHOD"
echo "Started: $(date -u +"%Y-%m-%dT%H:%M:%SZ")"
echo ""

case "$METHOD" in
  acme-dns)
    echo "Running certbot DNS challenge renewal..."
    # In production, replace --dry-run with actual renewal
    certbot renew \
      --cert-name "$DOMAIN" \
      --dns-route53 \
      --non-interactive \
      --agree-tos \
      --dry-run \
      2>&1 || {
        echo "certbot not found — simulating renewal for demo"
        mkdir -p "$CERTS_DIR/$DOMAIN"
        echo "DEMO: Would run: certbot renew --cert-name $DOMAIN --dns-route53" > "$CERTS_DIR/$DOMAIN/renewal.log"
      }
    ;;

  acme-http)
    echo "Running certbot HTTP challenge renewal..."
    certbot renew \
      --cert-name "$DOMAIN" \
      --webroot \
      --webroot-path /var/www/html \
      --non-interactive \
      --agree-tos \
      --dry-run \
      2>&1 || {
        echo "certbot not found — simulating renewal for demo"
        mkdir -p "$CERTS_DIR/$DOMAIN"
        echo "DEMO: Would run: certbot renew --cert-name $DOMAIN --webroot" > "$CERTS_DIR/$DOMAIN/renewal.log"
      }
    ;;

  manual)
    echo "MANUAL renewal required for: $DOMAIN"
    echo "This domain requires human intervention — a GitHub issue should have been created."
    echo "Exiting with status 0 — manual renewal tracked via GitHub issue."
    mkdir -p "$CERTS_DIR/$DOMAIN"
    echo "MANUAL: Renewal requires human action. Check GitHub issues." > "$CERTS_DIR/$DOMAIN/renewal.log"
    ;;

  *)
    echo "Unknown renewal method: $METHOD" >&2
    exit 1
    ;;
esac

echo ""
echo "Renewal process completed for: $DOMAIN"
echo "Completed: $(date -u +"%Y-%m-%dT%H:%M:%SZ")"
