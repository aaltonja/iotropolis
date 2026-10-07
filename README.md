# iotropolis

Monorepo for the full home system — physical node provisioning, Kubernetes workloads, and OS configuration.

## Repository structure

```
iotropolis/
  .mcp.json             # Shared GitHub MCP server configuration
  .github/agents/       # Repo-owned Copilot agent profiles
  ops/
    node-observer/      # Pi-hosted weekly review and draft PR pipeline
  os/
    install.sh          # Legacy manual reference runbook (superseded by Ansible)
    ansible/            # Automated node provisioning — see os/ansible/README.md
  iac/
    k8s/
      terraform/        # Kubernetes workloads via Terraform + Helm — see iac/k8s/terraform/README.md
```

## Stack overview

| Layer | Tooling | Docs |
|---|---|---|
| Physical node OS | Ansible | [os/ansible/README.md](os/ansible/README.md) |
| Kubernetes workloads | Terraform + Helm | [iac/k8s/terraform/README.md](iac/k8s/terraform/README.md) |
| Dependency updates | Renovate | [.github/renovate.json](.github/renovate.json) |
| Agent GitHub access | GitHub MCP server | [.mcp.json](.mcp.json) |
| Vulnerability scanning | Trivy (GitHub Actions) | [.github/workflows/security-scan.yml](.github/workflows/security-scan.yml) |
| Node improvement reviews | Copilot CLI + systemd (opt-in, on the Pi) | [ops/node-observer/README.md](ops/node-observer/README.md) |

The shared GitHub MCP configuration contains no credentials. Authenticate the server in your editor with an account that can access this repository; a working `gh` CLI login does not imply that the MCP server has the same access.

The opt-in node observer runs independently of your local machine, compares
sanitized health observations with tracked configuration, follows up on prior
findings and PRs without reading raw logs, and may open an
evidence-backed draft PR. It never applies changes or merges PRs. Its agent,
scripts, schedule and Ansible deployment live in this repo; recovery still
requires SSH access and the encrypted vault's password.
Optional Telegram notifications report completion/failure, finding counts and
draft PR links without sending AI-written findings or raw telemetry.

## Hardware

- **Node**: Raspberry Pi 5 in Argon One V3 case
- **Storage**: 465 GB NVMe (boot + cluster storage)
- **Zigbee coordinator**: Sonoff Zigbee 3.0 USB Dongle Plus V2
- **Kubernetes**: MicroK8s `1.35/stable` (single-node, multi-node expansion planned)

## Tunnel / remote access

Cloudflare Tunnel (`cloudflared`) runs as a Docker container on the node and exposes cluster ingresses externally without open inbound ports.