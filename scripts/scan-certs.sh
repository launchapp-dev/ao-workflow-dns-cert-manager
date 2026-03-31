#!/usr/bin/env bash
# scan-certs.sh — Scan all domains in config/domains.yaml for TLS cert info and DNS records
# Usage: scripts/scan-certs.sh [--deep] [--output-dir <dir>]
#
# Standard mode: extracts cert expiry, issuer, SANs, and basic DNS
# Deep mode (--deep): adds full chain validation, TLS protocol check, cipher suite listing

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
CONFIG="$PROJECT_ROOT/config/domains.yaml"
OUTPUT_DIR="$PROJECT_ROOT/data/scan-results"
DEEP=false

# Parse arguments
while [[ $# -gt 0 ]]; do
  case "$1" in
    --deep) DEEP=true; shift ;;
    --output-dir) OUTPUT_DIR="$2"; shift 2 ;;
    *) echo "Unknown argument: $1" >&2; exit 1 ;;
  esac
done

mkdir -p "$OUTPUT_DIR"
SCAN_TS=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
echo "=== Certificate Scan Started: $SCAN_TS ===" | tee "$OUTPUT_DIR/scan.log"
echo "Mode: $([ "$DEEP" = true ] && echo 'DEEP' || echo 'STANDARD')" >> "$OUTPUT_DIR/scan.log"

# Parse domains from YAML (requires yq or python3)
if command -v yq &>/dev/null; then
  DOMAINS=$(yq e '.domains[].domain' "$CONFIG")
else
  DOMAINS=$(python3 -c "
import yaml, sys
with open('$CONFIG') as f:
    data = yaml.safe_load(f)
for d in data['domains']:
    print(d['domain'])
    for sub in d.get('check_subdomains', []):
        print(f\"{sub}.{d['domain']}\")
")
fi

TIMEOUT=10
DIG_TIMEOUT=5

scan_domain() {
  local host="$1"
  local outfile="$OUTPUT_DIR/${host}.txt"

  echo "--- Scanning: $host ---" | tee -a "$OUTPUT_DIR/scan.log"

  {
    echo "=== SCAN: $host ==="
    echo "=== TIMESTAMP: $(date -u +"%Y-%m-%dT%H:%M:%SZ") ==="
    echo ""

    echo "=== OPENSSL CERT INFO ==="
    if openssl s_client \
        -connect "${host}:443" \
        -servername "$host" \
        -timeout "$TIMEOUT" \
        </dev/null 2>&1 | \
        openssl x509 -noout -text -dates -serial -subject -issuer -fingerprint -ext subjectAltName 2>&1; then
      echo "OPENSSL_STATUS: OK"
    else
      echo "OPENSSL_STATUS: FAILED"
    fi

    echo ""
    echo "=== OPENSSL EXPIRY CHECK ==="
    openssl s_client \
        -connect "${host}:443" \
        -servername "$host" \
        -timeout "$TIMEOUT" \
        </dev/null 2>&1 | \
        openssl x509 -noout -checkend 0 2>&1 || echo "CERT_EXPIRED: YES"

    echo ""
    echo "=== DNS: A RECORD ==="
    dig +short A "$host" 2>&1 || echo "DIG_A_FAILED"

    echo ""
    echo "=== DNS: AAAA RECORD ==="
    dig +short AAAA "$host" 2>&1 || echo "DIG_AAAA_FAILED"

    echo ""
    echo "=== DNS: CNAME RECORD ==="
    dig +short CNAME "$host" 2>&1 || echo "NO_CNAME"

    echo ""
    echo "=== DNS: CAA RECORD ==="
    dig +short CAA "${host#*.}" 2>&1 || echo "NO_CAA"

    if [ "$DEEP" = true ]; then
      echo ""
      echo "=== DEEP: FULL CERT CHAIN ==="
      openssl s_client \
          -connect "${host}:443" \
          -servername "$host" \
          -showcerts \
          -timeout "$TIMEOUT" \
          </dev/null 2>&1 | \
          openssl verify -verbose 2>&1 || echo "CHAIN_VERIFY_FAILED"

      echo ""
      echo "=== DEEP: TLS PROTOCOLS ==="
      for proto in tls1 tls1_1 tls1_2 tls1_3; do
        result=$(openssl s_client \
            -connect "${host}:443" \
            -servername "$host" \
            -"$proto" \
            -timeout "$TIMEOUT" \
            </dev/null 2>&1 | head -5 || true)
        echo "PROTO_${proto^^}: $(echo "$result" | grep -E '(CONNECTED|handshake failure|no protocols)' | head -1 || echo 'UNKNOWN')"
      done

      echo ""
      echo "=== DEEP: DNS ALL RECORDS ==="
      for rtype in A AAAA CNAME MX TXT CAA NS; do
        echo "DNS_${rtype}:"
        dig +short "$rtype" "$host" 2>&1 || echo "  FAILED"
      done
    fi

  } > "$outfile" 2>&1

  echo "  Written: $outfile"
}

# Run scans (parallel with background jobs)
PIDS=()
for host in $DOMAINS; do
  scan_domain "$host" &
  PIDS+=($!)
  # Limit parallelism to 10
  if [ ${#PIDS[@]} -ge 10 ]; then
    wait "${PIDS[0]}"
    PIDS=("${PIDS[@]:1}")
  fi
done

# Wait for remaining jobs
for pid in "${PIDS[@]}"; do
  wait "$pid"
done

echo ""
echo "=== Scan Complete: $(date -u +"%Y-%m-%dT%H:%M:%SZ") ===" | tee -a "$OUTPUT_DIR/scan.log"
echo "Output written to: $OUTPUT_DIR"
