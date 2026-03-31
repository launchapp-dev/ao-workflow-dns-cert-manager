# dns-cert-manager

Automated DNS and TLS certificate lifecycle management — audits all domains for expiry via `openssl`/`dig`, plans renewals, verifies deployments, and generates weekly health dashboards.

## Workflow Diagram

```
                      ┌─────────────────────────────────────────────────────────┐
                      │                   DAILY CERT AUDIT                      │
                      │                    (06:00 UTC)                          │
                      └────────────────────────┬────────────────────────────────┘
                                               │
                                  ┌────────────▼────────────┐
                                  │   scan-certificates     │
                                  │  (command: openssl/dig) │
                                  └────────────┬────────────┘
                                               │
                                  ┌────────────▼────────────┐
                                  │     analyze-certs       │
                                  │   [cert-auditor agent]  │
                                  └────────┬────────┬───────┘
                                           │        │
                              all-healthy  │        │ action-needed
                                           │        │
                          ┌────────────────┘        │
                          │                         ▼
                          │              ┌───────────────────────┐
                          │              │    plan-renewals       │
                          │              │ [renewal-manager agent]│
                          │              └──────────┬────────────┘
                          │                         │
                          └──────────┬──────────────┘
                                     │
                          ┌──────────▼──────────────┐
                          │   generate-daily-alert   │
                          │ [dashboard-generator]    │
                          └──────────────────────────┘


                      ┌─────────────────────────────────────────────────────────┐
                      │                  ON-DEMAND RENEWAL                      │
                      │         ao queue enqueue --workflow-ref cert-renew      │
                      └────────────────────────┬────────────────────────────────┘
                                               │
                              ┌────────────────▼────────────────┐
                              │        execute-renewal           │
                              │    (command: certbot/acme.sh)    │
                              └────────────────┬────────────────┘
                                               │
                              ┌────────────────▼────────────────┐
                              │        post-renewal-scan         │
                              │     (command: openssl/curl)      │
                              └────────────────┬────────────────┘
                                               │
                              ┌────────────────▼────────────────┐
                              │       verify-deployment          │
                              │  [deployment-verifier agent]     │
                              └──────────┬──────────────┬───────┘
                                         │              │
                                  verified│              │failed (up to 3x rework)
                                         │              │
                              ┌──────────▼──┐    ┌──────▼────────────┐
                              │  update-    │    │  post-renewal-scan │
                              │  inventory  │    │  (retry after wait)│
                              │[cert-auditor│    └────────────────────┘
                              └─────────────┘


                      ┌──────────────────┐    ┌──────────────────────────┐
                      │  WEEKLY DASHBOARD │    │    MONTHLY FULL AUDIT    │
                      │  (Mon 08:00 UTC) │    │    (1st of month 09:00)  │
                      └────────┬─────────┘    └────────────┬─────────────┘
                               │                           │
                      ┌────────▼─────────┐      ┌─────────▼──────────────┐
                      │ collect-metrics  │      │       deep-scan         │
                      │ (full scan run)  │      │ (openssl verify + proto │
                      └────────┬─────────┘      │  + cipher + DNS audit)  │
                               │                └─────────┬──────────────┘
                      ┌────────▼─────────┐               │
                      │generate-weekly-  │     ┌─────────▼──────────────┐
                      │  dashboard       │     │      audit-report       │
                      │[dashboard-gen]   │     │    [cert-auditor]       │
                      └──────────────────┘     └────────────────────────┘
```

## Quick Start

```bash
cd examples/dns-cert-manager

# Start the daemon
ao daemon start --autonomous

# Run a manual audit right now
ao workflow run cert-audit

# Renew a specific domain
ao queue enqueue \
  --title "Renew example.com" \
  --description '{"domain":"example.com","method":"acme-dns"}' \
  --workflow-ref cert-renew

# Watch live progress
ao daemon stream --pretty

# Check the daily alert report
cat reports/daily-alert.md
```

## Agents

| Agent | Model | Role |
|-------|-------|------|
| **cert-auditor** | claude-sonnet-4-6 | Parses openssl/dig output, classifies cert health, maintains inventory |
| **renewal-manager** | claude-sonnet-4-6 | Decides renewal strategy (auto/manual/escalate), creates GitHub issues |
| **deployment-verifier** | claude-haiku-4-5 | Validates post-renewal TLS handshake, DNS propagation, HTTPS reachability |
| **dashboard-generator** | claude-haiku-4-5 | Produces daily alerts, weekly dashboards, trend reports |

## AO Features Demonstrated

- **Scheduled workflows** — Daily audit at 06:00, weekly dashboard Monday 08:00, monthly full audit on the 1st
- **Command phases** — Real `openssl s_client`, `dig`, `curl`, `certbot` CLI invocations
- **Decision contracts** — `analyze-certs` outputs `all-healthy` or `action-needed` to route flow
- **Rework loops** — `verify-deployment` retries `post-renewal-scan` up to 3 times on failure
- **Multi-agent pipeline** — 4 agents with distinct expertise and appropriate model sizes
- **GitHub MCP integration** — `renewal-manager` creates labeled issues for manual-review certs
- **Output contracts** — Structured JSON inventory written to `data/inventory/cert-inventory.json`
- **Conditional routing** — `all-healthy` verdict skips renewal planning entirely

## Requirements

### Tools (must be installed)
- `openssl` — TLS certificate inspection
- `dig` — DNS record queries
- `curl` — HTTPS endpoint validation
- `certbot` — ACME certificate renewal (or `acme.sh` as alternative)
- `python3` with `pyyaml` — YAML config parsing in scripts

### API Keys
| Variable | Used By | Purpose |
|----------|---------|---------|
| `GITHUB_TOKEN` | renewal-manager | Create issues for manual-review certs |

### MCP Servers
| Server | Package |
|--------|---------|
| filesystem | `@modelcontextprotocol/server-filesystem` |
| github | `gh-cli-mcp` |
| sequential-thinking | `@modelcontextprotocol/server-sequential-thinking` |

## Directory Structure

```
examples/dns-cert-manager/
├── .ao/workflows/
│   ├── agents.yaml           # 4 agents: cert-auditor, renewal-manager, deployment-verifier, dashboard-generator
│   ├── phases.yaml           # 11 phases across 4 workflows
│   ├── workflows.yaml        # cert-audit, cert-renew, weekly-dashboard, monthly-full-audit
│   ├── mcp-servers.yaml      # filesystem, github, sequential-thinking
│   └── schedules.yaml        # daily, weekly, monthly
├── config/
│   ├── domains.yaml          # Domain list with metadata, owners, renewal methods
│   └── thresholds.yaml       # Alert thresholds and scan settings
├── scripts/
│   ├── scan-certs.sh         # openssl + dig scanner (parallel, supports --deep flag)
│   ├── renew-cert.sh         # ACME renewal wrapper (certbot/acme-http/acme-dns)
│   └── verify-cert.sh        # Post-deployment TLS + DNS + HTTPS verification
├── data/
│   ├── inventory/            # cert-inventory.json — current state of all certs
│   ├── scan-results/         # Raw openssl/dig output per domain
│   ├── renewals/             # history.json, pending.json
│   ├── certs/                # Downloaded/renewed cert files
│   └── metrics/              # weekly-trends.json
├── reports/                  # daily-alert.md, weekly-dashboard.md, monthly-audit.md
├── templates/                # Report templates
├── CLAUDE.md
└── README.md
```
