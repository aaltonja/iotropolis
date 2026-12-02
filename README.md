# iotropolis

Monorepo for the full home system — physical node provisioning, Kubernetes workloads, and OS configuration.

## Repository structure

```
iotropolis/
  .mcp.json             # Shared GitHub MCP server configuration
  .github/agents/       # Repo-owned Copilot agent profiles
  ops/
    backups/            # Application-consistent encrypted backup orchestration
    node-observer/      # Pi-hosted weekly review and draft PR pipeline
  os/
    install.sh          # Legacy manual reference runbook (superseded by Ansible)
    ansible/            # Automated node provisioning — see os/ansible/README.md
  iac/
    backups/
      terraform/        # Private encrypted-backup S3 storage; manually applied
    k8s/
      terraform/        # Kubernetes workloads via Terraform + Helm — see iac/k8s/terraform/README.md
```

## Stack overview

| Layer | Tooling | Docs |
|---|---|---|
| Physical node OS | Ansible | [os/ansible/README.md](os/ansible/README.md) |
| Kubernetes workloads | Terraform + Helm; merged changes applied by a Pi-hosted GitHub Actions runner | [iac/k8s/terraform/README.md](iac/k8s/terraform/README.md) |
| Encrypted backups | Restic + private AWS S3; daily 00:30, 7/4/3 retention; full file/database recovery tested | [ops/backups/README.md](ops/backups/README.md) |
| Dependency updates | Renovate | [.github/renovate.json](.github/renovate.json) |
| Workflow validation | actionlint with the Pi runner label declared in `.github/actionlint.yaml` | [.github/workflows/](.github/workflows/) |
| Agent GitHub access | GitHub MCP server | [.mcp.json](.mcp.json) |
| Vulnerability scanning | Trivy (GitHub Actions) | [.github/workflows/security-scan.yml](.github/workflows/security-scan.yml) |
| Node improvement reviews | Copilot CLI + systemd (opt-in, on the Pi) | [ops/node-observer/README.md](ops/node-observer/README.md) |

The shared GitHub MCP configuration contains no credentials. Authenticate the server in your editor with an account that can access this repository; a working `gh` CLI login does not imply that the MCP server has the same access.

For on-demand code review, select [Ansible reviewer](.github/agents/ansible-reviewer.agent.md)
or [Terraform reviewer](.github/agents/terraform-reviewer.agent.md) in the editor.
Both have only read/search tools: they report actionable findings without
editing files, running commands, or deploying changes. These profiles are not
automatically invoked by the Terraform workflows.

The opt-in node observer runs independently of your local machine, compares
sanitized health observations with tracked configuration, follows up on prior
findings and PRs without reading raw logs, and may open an
evidence-backed draft PR. It never applies changes or merges PRs. Its agent,
scripts, schedule and Ansible deployment live in this repo; recovery still
requires SSH access and the encrypted vault's password.
Optional Telegram notifications report completion/failure, finding counts and
draft PR links without sending AI-written findings or raw telemetry.

## Dependency updates

Renovate checks Helm charts and separately tracks the explicitly pinned
Zigbee2MQTT, Nextcloud, and Traefik application images, including Nextcloud's
image digest. Traefik's chart is tracked separately; Gateway API CRD releases
are dashboard-only and require a manual bundle and upgrade review. Updating a
chart does not override an explicit application image tag. Image updates are
separate from Helm chart updates. Renovate PRs require review and merge; Terraform changes merged to
`main` are automatically applied to the cluster by the self-hosted runner on
the Pi. PR validation runs on GitHub-hosted runners and does not receive
cluster or state credentials.

Updates follow the Monday-before-06:00 schedule in the Europe/Helsinki timezone.
The repository's Dependency Dashboard lists updates awaiting the schedule and
allows requesting individual PRs immediately.

An application update does not guarantee a patched PHP or Node.js runtime.
Verify the actual ARM64 runtime before deploying security updates, and follow
the application's supported upgrade path, especially for Nextcloud major
versions.

## TODO / deferred maintenance

Reviewed **2026-11-05**, after the application maintenance batch. These are
deliberately deferred follow-ups, not authorization to change the live node.
Normal backups, alerts and dependency review continue during the quiet period.
Update this checklist when work is completed; do not rely on chat history.
See the [maintenance acceptance](iac/k8s/terraform/README.md#application-maintenance-acceptance-2026-11-05)
for the deployed versions and verification evidence.

- [ ] **Full node rebuild and restored application startup.** Wait for spare
  hardware or a suitable isolated environment; never wipe the current node for
  this test. Provision the OS/node with Ansible, rebuild the cluster/workloads
  with Terraform, restore matching application files/configuration/databases
  from S3, and verify application startup, login, file access and integrations.
  Record the steps, gaps and result as a repeatable recovery runbook. The
  existing isolated recovery verified 48,090 files, two SQLite integrity checks
  and a PostgreSQL import with 127 tables; it did **not** prove application
  startup or full OS/node recovery. See [recovery testing](ops/backups/README.md#isolated-full-recovery-test).
- [ ] **Ubuntu 24.04 -> 26 LTS, in a separate maintenance window.** Keep 24.04
  until ARM64 MicroK8s, Docker, Argon One V3 and GitHub runner compatibility and
  a full OS/NVMe recovery method are established. Deliberately adapt/test the
  runner role's Ubuntu assertion and release-specific dependencies first.
  Verify local access, fresh backups, networking, cooling, storage, applications
  and a successful post-upgrade backup. Do not combine with DB/cluster upgrades.
  See [Ubuntu readiness](os/ansible/README.md#validation-and-ubuntu-release-readiness).
- [ ] **PostgreSQL 17 -> 18 data migration.** Renovate [PR #39](https://github.com/aaltonja/iotropolis/pull/39)
  remains intentionally open. Prepare a supported migration procedure,
  application compatibility checks, a fresh backup and a matching-data rollback
  plan; test in isolation before merging. Changing the container image alone is
  not a migration. Acceptance must include Nextcloud database access and
  authenticated file operations.
- [x] **Verify Nextcloud administrator password login.** The owner confirmed
  successful interactive administrator login on **2026-11-05**. Nextcloud 35.0.2
  passed authenticated WebDAV read/write/delete using a temporary app token
  that was revoked. The earlier HTTP 401 with the stored Kubernetes password
  does not indicate a failed interactive login. No password was reset;
  synchronization of that stored secret was not verified.
- [ ] **Refresh recovery acceptance after the major updates and review pins.**
  Run the existing isolated full recovery test against a current production
  snapshot in a suitable maintenance window, record its receipt/limitations,
  and retain the newly accepted point before retiring any older one.
  Separately review the extra `pre-nextcloud-35-from33` / `pre-nextcloud-35-from34`
  rollback snapshots after the new version has settled; they are outside normal
  daily retention and accumulate storage cost. These rollback points and the
  successful post-upgrade backup are **not** new full restore-test acceptances.
  Keep the currently accepted recovery point until its replacement is verified.
  See [backup operation and retention](ops/backups/README.md).

## Hardware

- **Node**: Raspberry Pi 5 in Argon One V3 case
- **Storage**: 465 GB NVMe (boot + cluster storage)
- **Zigbee coordinator**: Sonoff Zigbee 3.0 USB Dongle Plus V2
- **Kubernetes**: MicroK8s `1.36/stable` (single-node); [explicit guarded upgrades](os/ansible/README.md#explicit-microk8s-minor-upgrades)

## Tunnel / remote access

Cloudflare Tunnel (`cloudflared`) runs as a Docker container on the node and exposes cluster ingresses externally without open inbound ports.