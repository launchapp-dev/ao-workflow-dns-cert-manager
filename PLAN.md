# DNS & Certificate Manager — Workflow Plan

## Overview

Automated DNS and TLS certificate lifecycle management. Audits certificates across domains for expiry, generates renewal requests, verifies deployments, and produces weekly health dashboards. All built on real CLI tools (`openssl`, `dig`, `curl`) and filesystem MCP.

## Agents

| Agent | Model | Role |
|---|---|---|
| **cert-auditor** | claude-sonnet-4-6 | Scans domains, inspects certs via openssl/dig, classifies status |
| **renewal-manager** | claude-sonnet-4-6 | Decides renewal strategy, generates ACME renewal commands, tracks requests |
| **deployment-verifier** | claude-haiku-4-5 | Validates TLS handshake post-deployment, checks DNS propagation |
| **dashboard-generator** | claude-haiku-4-5 | Produces markdown health dashboards and alert summaries |

## Phase Pipeline

### Workflow 1: `cert-audit` (daily — scheduled)

1. **scan-certificates** (command phase)
   - Runs `openssl s_client` against each domain in `config/domains.yaml`
   - Runs `dig` for DNS record validation
   - Outputs raw cert data to `data/scan-results/`

2. **analyze-certs** (agent: cert-auditor)
   - Reads scan results, extracts expiry dates, issuer info, SANs
   - Classifies each cert: `valid` | `expiring-soon` | `expired` | `revoked`
   - Writes `data/inventory/cert-inventory.json`
   - Decision contract: `{ verdict: "all-healthy" | "action-needed", domains_at_risk: [...] }`

3. **plan-renewals** (agent: renewal-manager)
   - Only runs if analyze-certs verdict = `action-needed`
   - For each at-risk domain, decides: `auto-renew` | `manual-review` | `escalate`
   - Generates renewal plan in `data/renewals/pending.json`
   - Decision contract: `{ verdict: "renewals-planned" | "escalation-needed", renewal_count: N }`

4. **generate-alerts** (agent: dashboard-generator)
   - Reads inventory + renewal plan
   - Produces alert summary: `reports/daily-alert.md`
   - Categorizes by urgency: 7-day, 14-day, 30-day windows

### Workflow 2: `cert-renew` (on-demand, queued per domain)

1. **execute-renewal** (command phase)
   - Runs ACME/certbot commands for the target domain
   - Outputs new cert files to `data/certs/`

2. **verify-deployment** (agent: deployment-verifier)
   - Runs `openssl s_client` to verify new cert is served
   - Runs `curl -vI` to check HTTPS endpoint
   - Checks DNS propagation with `dig`
   - Decision contract: `{ verdict: "verified" | "failed", details: "..." }`

3. **update-inventory** (agent: cert-auditor)
   - Updates `data/inventory/cert-inventory.json` with new cert details
   - Logs renewal in `data/renewals/history.json`

### Workflow 3: `weekly-dashboard` (weekly — scheduled)

1. **collect-metrics** (command phase)
   - Runs full scan across all domains (same as scan-certificates)
   - Collects historical data from `data/renewals/history.json`

2. **generate-dashboard** (agent: dashboard-generator)
   - Produces comprehensive health dashboard: `reports/weekly-dashboard.md`
   - Includes: cert inventory table, expiry timeline, renewal history, risk summary
   - Writes trend data to `data/metrics/weekly-trends.json`

### Workflow 4: `monthly-full-audit` (monthly — scheduled)

1. **deep-scan** (command phase)
   - Full cert chain validation with `openssl verify`
   - DNS configuration audit with `dig` (all record types)
   - TLS configuration check (protocol versions, cipher suites)

2. **audit-report** (agent: cert-auditor)
   - Comprehensive audit: cert chain issues, weak ciphers, DNS misconfigs
   - Writes `reports/monthly-audit.md`

## MCP Servers

| Server | Purpose |
|---|---|
| `filesystem` | Read/write config, data, reports |
| `github` | Create issues for manual-review certs, track renewal PRs |
| `sequential-thinking` | Complex renewal decision logic |

## Directory Structure

```
examples/dns-cert-manager/
├── .ao/workflows/
│   ├── agents.yaml
│   ├── phases.yaml
│   ├── workflows.yaml
│   ├── mcp-servers.yaml
│   └── schedules.yaml
├── config/
│   ├── domains.yaml          # Domain list with metadata
│   └── thresholds.yaml       # Alert thresholds (7/14/30 days)
├── scripts/
│   ├── scan-certs.sh         # openssl + dig scanner
│   ├── renew-cert.sh         # ACME renewal wrapper
│   └── verify-cert.sh        # Post-deployment verification
├── data/
│   ├── inventory/            # Current cert inventory
│   ├── scan-results/         # Raw scan output
│   ├── renewals/             # Renewal plans + history
│   ├── certs/                # Downloaded/renewed certs
│   └── metrics/              # Weekly trend data
├── reports/                  # Generated dashboards and alerts
├── templates/
│   ├── daily-alert.md        # Alert template
│   ├── weekly-dashboard.md   # Dashboard template
│   └── monthly-audit.md      # Audit report template
├── CLAUDE.md
└── README.md
```

## Supporting Files

### config/domains.yaml (sample)
```yaml
domains:
  - domain: example.com
    ports: [443]
    check_subdomains: [www, api, mail]
    owner: platform-team
    renewal_method: acme-dns
  - domain: app.example.io
    ports: [443, 8443]
    owner: product-team
    renewal_method: manual
```

### config/thresholds.yaml
```yaml
alert_thresholds:
  critical: 7    # days
  warning: 14
  notice: 30
auto_renew_threshold: 30
escalation_threshold: 7
```

### scripts/scan-certs.sh
Uses `openssl s_client -connect <host>:443 -servername <host>` to extract cert details,
`openssl x509 -noout -dates -subject -issuer` for parsing, and `dig +short` for DNS validation.

## Key AO Features Demonstrated

- **Scheduled workflows**: Daily audit, weekly dashboard, monthly full audit
- **Command phases**: Real CLI tools (openssl, dig, curl, certbot)
- **Decision contracts**: cert status classification, renewal action routing
- **Rework loops**: Failed verification triggers re-scan
- **Multi-agent collaboration**: 4 agents with distinct roles
- **GitHub integration**: Issues for manual-review certs
