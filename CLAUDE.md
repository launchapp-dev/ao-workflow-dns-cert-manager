# DNS & Certificate Manager — Agent Context

This project automates TLS certificate lifecycle management for infrastructure teams.
It runs fully on autopilot via AO, performing daily audits, planning renewals, verifying deployments,
and generating health dashboards — all using real CLI tools (openssl, dig, curl, certbot).

## What This Repo Does

1. **Daily audit** (06:00 UTC) — Scans all domains in `config/domains.yaml` using `openssl s_client`
   and `dig`, classifies cert health (valid/expiring-soon/expiring-critical/expired/error),
   and generates a daily alert report at `reports/daily-alert.md`.

2. **Renewal planning** — For at-risk certs, decides auto-renew (ACME) vs manual-review vs escalate.
   Creates GitHub issues for anything requiring human intervention.

3. **On-demand renewal** — Queue a domain via `ao queue enqueue --workflow-ref cert-renew` with
   `{"domain":"example.com","method":"acme-dns"}` as the dispatch input. The workflow executes
   certbot, verifies the new cert deployed correctly, and updates the inventory.

4. **Weekly dashboard** (Monday 08:00) — Full inventory table, renewal history, trend data.

5. **Monthly full audit** (1st of month) — Deep TLS security audit: protocol versions,
   cipher suites, cert chain validation, DNS configuration review.

## Key Files

- `config/domains.yaml` — Add/remove domains here. Include `owner`, `renewal_method`, `check_subdomains`.
- `config/thresholds.yaml` — Alert thresholds and scan configuration.
- `data/inventory/cert-inventory.json` — Current cert status (written by cert-auditor agent).
- `data/renewals/history.json` — All-time renewal history (never delete — used for cooldown checks).
- `data/renewals/pending.json` — Current renewal queue (written by renewal-manager, transient).
- `reports/` — Dashboard outputs. Safe to read; regenerated on each workflow run.

## Agents and Their Data Flows

```
scan-certs.sh ──► data/scan-results/       ──► cert-auditor ──► data/inventory/cert-inventory.json
                                                                         │
                                                              renewal-manager ──► data/renewals/pending.json
                                                                         │              │
                                                              GitHub issues (manual) ──┘
                                                                         │
                                                              scripts/auto-renew-<domain>.sh (auto)
                                                                         │
                                                              certbot renew ──► verify-cert.sh
                                                                         │
                                                              deployment-verifier ──► update-inventory
                                                                         │
                                                              dashboard-generator ──► reports/
```

## Adding a New Domain

Edit `config/domains.yaml` and add an entry:
```yaml
- domain: newdomain.example.com
  ports: [443]
  check_subdomains: []
  owner: your-team
  renewal_method: acme-dns   # or acme-http, manual
  github_repo: org/your-repo
  notes: "Brief description"
```

The next daily audit will pick it up automatically.

## Renewal Methods

- `acme-dns` — Let's Encrypt via DNS-01 challenge (requires DNS API access, e.g. Route53)
- `acme-http` — Let's Encrypt via HTTP-01 challenge (requires webroot access on the server)
- `manual` — Commercial CA or EV cert — triggers a GitHub issue, no automation

## Troubleshooting

- **Scan fails for a domain** — Check if port 443 is open and reachable from the runner host.
  The domain will be classified as `error` in the inventory.
- **Certbot fails** — Check DNS API credentials are configured. For demo purposes, scripts
  include `--dry-run` fallback to simulate renewal without making actual changes.
- **Verify-deployment loops** — If rework exceeds 3 attempts, check DNS propagation TTLs.
  New certs can take 5–60 minutes to propagate globally.
- **Missing data files** — Run `ao workflow run cert-audit` to bootstrap the inventory.

## Environment Variables Required

```bash
export GITHUB_TOKEN=ghp_...   # GitHub personal access token with repo + issues scope
```
