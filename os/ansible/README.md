# iotropolis — Node Ansible

Provisions and configures the physical Raspberry Pi 5 node running the MicroK8s cluster.

## Prerequisites

- Ansible >= 2.15 installed locally (`brew install ansible`)
- SSH access to the node (entry for `rpi5` in `~/.ssh/config`)
- Ansible collections installed (see below)

## First-time setup

```bash
cd os/ansible

# Install required Ansible collections
ansible-galaxy collection install -r requirements.yml

# Create vault-encrypted file for secrets
# You will be prompted for a vault password — store it in e.g. 1Password
ansible-vault create group_vars/all/vault.yml
```

Add the following to `vault.yml` (the vault file is encrypted at rest and must never be committed unencrypted):

```yaml
vault_cloudflared_tunnel_token: "your-token-from-cloudflare-dashboard"
```

## Usage

```bash
# Dry run — shows what would change without touching anything
ansible-playbook -i inventory.yml playbook.yml --check --ask-vault-pass

# Apply
ansible-playbook -i inventory.yml playbook.yml --ask-vault-pass

# Run a tagged role (not the full provisioning/dist-upgrade play)
ansible-playbook -i inventory.yml playbook.yml --tags restic_backup
```

## Validation and Ubuntu release readiness

The [Ansible CI workflow](../../.github/workflows/ansible-validate.yml) checks
inventory parsing, both playbooks' syntax and ansible-lint's minimum profile
(load/schema/syntax correctness). It runs on GitHub-hosted runners, without SSH,
sudo on the Pi, a vault password or cloud credentials. A temporary copy excludes
the encrypted vault and local controller configuration. It also runs the
host-path guard against local fixtures, but does not execute provisioning tasks
or prove idempotency, check-mode behavior or Ubuntu 26 compatibility.
The minimum profile is an initial baseline, not a full production lint audit.
Controller dependencies are pinned in [requirements-ci.txt](requirements-ci.txt);
collections use the existing [requirements.yml](requirements.yml).

The inventory uses Ubuntu's `/usr/bin/python3` rather than a version-specific
Python path. This avoids a stale interpreter path after a future release upgrade;
it does **not** make an OS upgrade approved or unattended. Normal apt maintenance
does not perform Ubuntu release upgrades.

Keep the current Ubuntu 24.04 node intact. Before a separate Ubuntu 26 maintenance:

- Confirm ARM64 support for MicroK8s, Docker's target-release repository,
  Argon One V3 fan/power tooling and the GitHub runner's native dependencies.
- Update/test the runner role deliberately: it currently rejects anything other
  than Ubuntu 24.04 and installs release-specific `libicu74`. Do not bypass that
  assertion merely to make provisioning pass.
- Verify fresh off-node backups and recovery credentials, plus a bootable
  full OS/NVMe recovery method and local access. Application Restic snapshots
  alone do not restore the OS, bootloader, networking or all host configuration.
- Schedule downtime, stop deployments/maintenance, and validate SSH/network,
  storage/USB coordinator, cooling, Docker, MicroK8s, certificates, applications,
  monitoring and a new backup after upgrading. Do not mix this with DB or
  Kubernetes upgrades.

A destructive node-rebuild/startup drill is deferred until spare hardware or
another suitable isolated environment is available; never wipe the live node
to perform it. The completed isolated file/database restore remains useful,
but is not proof of a full node rebuild.

### Host-path provisioner

The node's host-path provisioner was updated to `cdkbot/hostpath-provisioner:1.6.0`
and its `microk8s-hostpath` ClusterRole was granted `patch` on persistent volumes,
following the [upstream fix](https://github.com/canonical/microk8s-core-addons/pull/359)
for repeated deprecated Endpoints warnings. A temporary claim was provisioned and
tested for read/write, and the existing claims remained bound.

The core addon checkout was reconciled with the source bundled in the installed
MicroK8s snap. The MicroK8s role checks the host-path manifest before enabling
addons and checks the live deployment and ClusterRole afterward; it fails if the
image is older than 1.6.0 or the persistent-volume patch permission is missing.
Check mode validates the manifest but skips the live check because enabling an
addon is skipped in check mode. On a fresh host where MicroK8s is not installed,
check mode skips both checks.

The guard does not prevent manual addon commands. Before manually re-enabling or
updating the addon, verify the checkout's image and RBAC; do not disable host-path
storage as an upgrade shortcut.

## Roles

| Role | What it does |
|---|---|
| `base` | `apt` upgrade, base packages, automatic stable Ubuntu/Docker apt updates, maintenance-window reboot, timezone, DNS config, conditional reboot during manual full runs |
| `argon_case` | Installs Argon One V3 control script, deploys fan curve config, ensures `argononed` service is running |
| `docker` | Installs Docker CE from the official repo (arm64), adds user to `docker` group |
| `microk8s` | Installs MicroK8s via snap, enables addons, configures UFW firewall rules |
| `zsh` | Sets ZSH as default shell, installs oh-my-zsh, configures theme and plugins, adds `kubectl` alias |
| `cloudflared` | Runs `cloudflared` as a named Docker container with `restart=always` |
| `node_observer` | Opt-in weekly Pi-hosted maintenance review of sanitized metrics, structured events and workload status with finding/PR follow-up; no raw logs or live changes. See [setup and recovery](../../ops/node-observer/README.md) |
| `github_runner` | Opt-in Ubuntu 24.04 ARM64 GitHub Actions runner for merged Terraform changes; dedicated user without sudo, Docker, or MicroK8s group membership. Registration and deploy credentials are provisioned separately. See [deployment setup](../../iac/k8s/terraform/README.md#automated-deployment) |
| `restic_backup` | Restic tool/credentials, application-consistent staging service, crash recovery and gated daily timer; see [backup operation](../../ops/backups/README.md) |

## Configuration

All non-secret variables are in [`group_vars/all/vars.yml`](group_vars/all/vars.yml).

| Variable | Default | Description |
|---|---|---|
| `node_username` | `ubuntu` | OS user on the node |
| `node_timezone` | `Europe/Helsinki` | System timezone |
| `node_dns_servers` | `1.1.1.1 8.8.8.8 2001:14b8:1000::21` | Nameservers written to systemd-resolved — max 3 to stay within Kubernetes pod DNS limit |
| `node_fallback_dns` | `9.9.9.9` | Fallback DNS written to systemd-resolved |
| `microk8s_channel` | `1.36/stable` | Explicit MicroK8s snap track; existing channel switches require the dedicated maintenance playbook |
| `microk8s_addons` | `[rbac, dns, hostpath-storage, metrics-server]` | Addons to enable; RBAC enforces API authorization instead of MicroK8s' permissive `AlwaysAllow` mode |
| `microk8s_container_log_max_size` | `10Mi` | Max size per container log file before rotation |
| `microk8s_container_log_max_files` | `5` | Max rotated log files kept per container (limits promtail memory at startup) |
| `cloudflared_image` | `cloudflare/cloudflared:2026.3.0` | Docker image for the tunnel |
| `cloudflared_tunnel_token` | `{{ vault_cloudflared_tunnel_token }}` | Token from Cloudflare dashboard (vault) |
| `node_observer_enabled` | `false` | Deploy/enable the observer; setting false stops an existing deployment |
| `node_observer_telegram_enabled` | `true` | Send minimal Telegram status after each review and on collection/review failures; no AI report text |
| `vault_node_observer_telegram_token` | No default (encrypted vault) | Telegram bot token; required when notifications are enabled |
| `vault_node_observer_telegram_chat_id` | No default (encrypted vault) | Telegram destination chat ID; required when notifications are enabled |
| `node_observer_repository` | `aaltonja/iotropolis` | GitHub repository to review and propose changes to |
| `node_observer_base_branch` | `main` | Base branch containing the merged agent profile and configuration |
| `node_observer_calendar` | `Mon *-*-* 06:00:00 Europe/Helsinki` | systemd calendar schedule; Mondays with up to 15m jitter to conserve Copilot credits |
| `node_observer_prometheus_service` | `http:prometheus-server:80` | Kubernetes API proxy Service identifier in the `monitoring` namespace |
| `node_observer_copilot_version` | `v1.0.92` | Pinned Linux ARM64 Copilot CLI release |
| `node_observer_copilot_sha256` | See `vars.yml` | SHA-256 of the pinned Linux ARM64 archive; update with the version |
| `node_observer_copilot_model` | `auto` | Copilot model for reviews; `auto` lets Copilot choose. A specific model must be selectable for the Copilot token, otherwise the CLI reports it as not available |
| `vault_node_observer_copilot_token` | No default (encrypted vault) | Fine-grained PAT with Copilot Requests permission; required when enabled |
| `vault_node_observer_github_token` | No default (encrypted vault) | Repo-scoped Contents and Pull requests write PAT; required when enabled |
| `github_runner_enabled` | `true` | Runner is installed on the current Pi; false stops/disables its service without deleting credentials |
| `github_runner_service_enabled` | `true` | Keep the registered runner running; set false when bootstrapping a new host until registration and deploy credentials are ready |
| `github_runner_telegram_enabled` | `true` | Copy the existing `vault_node_observer_telegram_token` and `vault_node_observer_telegram_chat_id` into private runner-owned files for deploy status; false removes those copies |
| `github_runner_version` | `2.338.2` | Initial Linux ARM64 runner release; existing installations self-update and are not overwritten or downgraded by this role |
| `github_runner_sha256` | See `vars.yml` | Verified SHA-256 of the initial runner archive; update together with the version |
| `github_runner_terraform_version` | `1.17.3` | Terraform installed on the Pi for manual deployment checks; keep aligned with both Terraform workflows |
| `github_runner_terraform_sha256` | See `vars.yml` | SHA-256 from the official Terraform Linux ARM64 release checksums; update with the Terraform version |
| `restic_backup_enabled` | `true` | Foundation installed on the current Pi; does not initialize, schedule, delete or disable existing backups |
| `restic_backup_schedule_enabled` | `true` | Daily backup timer and 7/4/3 retention; enabled after successful isolated production recovery |
| `restic_backup_calendar` | `*-*-* 00:30:00 Europe/Helsinki` | Daily local staging/backup start, before apt maintenance |
| `restic_backup_upload_limit_kib` | `5120` | Restic upload cap in KiB/s (5 MiB/s, about 42 Mbit/s); must be positive; verify node connectivity when tuning |
| `vault_restic_repository` | No default (encrypted vault) | S3 URL for the dedicated private Stockholm repository |
| `vault_restic_aws_access_key_id` | No default (encrypted vault) | Dedicated backup identity access key ID |
| `vault_restic_aws_secret_access_key` | No default (encrypted vault) | Dedicated backup identity secret access key |
| `vault_restic_password` | No default (encrypted vault) | At least 32 characters; store separately in an off-node password manager before ingesting production data |

The runner is enabled on the existing Pi after a successful production apply
with no resource changes. When provisioning a fresh host, override
`github_runner_service_enabled=false` until registration, credentials, and
the initial plan have been verified; then enable the service.

## Restic foundation

Provision [the separate S3 stack](../../iac/backups/terraform/README.md), add
the four `vault_restic_*` values to the encrypted vault, and apply only this
role:

```bash
cd os/ansible
ansible-playbook playbook.yml --tags restic_backup -e restic_backup_enabled=true
```

Root uses `sudo /usr/local/sbin/iotropolis-restic <command>` on the Pi.
The wrapper loads root-only files without sourcing shell code and always uses
S3 Standard. Credentials, password and local Restic cache are root-only.
The [application backup service](../../ops/backups/README.md) runs daily at
00:30 Europe/Helsinki with 7/4/3 retention after recovery validation. Repository
creation is never automatic. Backup status reuses the existing
`vault_node_observer_telegram_token` and `vault_node_observer_telegram_chat_id`.
Setting
`restic_backup_enabled=false` skips provisioning but does not erase existing
files or backups.

Save the Restic password to a password manager outside the Pi. The encrypted
vault in Git is an additional recovery copy, dependent on its own vault
password. Never paste either password in chat, issues, PRs or logs.
Losing the Restic password makes the encrypted backups unrecoverable.
Legacy tar/SQL CronJobs and their dedicated image are retired.

The current Pi has the foundation installed and a version-2 S3 repository
initialized. A synthetic 64 KiB fixture passed encrypted backup, full repository
check and byte-for-byte restore. A second unchanged backup added zero data
bytes. Full production recovery passed on 2026-11-04 at 23:44 Europe/Helsinki:
48,090 files verified, two SQLite integrity checks, and 127 PostgreSQL tables
imported in isolation. This does not test application startup or a full node
rebuild. The password is saved in the off-node password manager. Routine backup
success is silent; backup failures and infrequent manual restore-test outcomes
send fixed-format Telegram status. An independent GitHub-hosted
[36-hour freshness check](../../ops/backups/README.md#independent-freshness-alert)
alerts once per incident even if the Pi is offline.

## Explicit MicroK8s minor upgrades

Use the [dedicated playbook](upgrade-microk8s.yml), not a full provisioning run:

```bash
ansible-playbook upgrade-microk8s.yml --check -e microk8s_upgrade_confirm=true
ansible-playbook upgrade-microk8s.yml -e microk8s_upgrade_confirm=true
```

The target is `microk8s_channel`; `microk8s_upgrade_confirm` defaults to false and
must be supplied for each invocation after release-note review and downtime
approval. No cron, unattended minor upgrade, automatic merge-triggered upgrade
or automatic downgrade is configured. The ordinary MicroK8s role refuses
channel changes on existing installations; fresh installs still use the channel.
Same-track snap patch releases remain managed by snapd.

Renovate watches the official Snap Store's **classic ARM64 latest/stable**
release using a custom datasource in [its configuration](../../.github/renovate.json).
The Snap Store request requires `X-Ubuntu-Series: 16` and
`X-Ubuntu-Architecture: arm64`. Its URL also includes `architecture=arm64` to
partition Renovate's URL-keyed HTTP cache from requests for other architectures;
the query parameter does not replace the architecture header. The transform
still rejects responses that are not classic ARM64 stable releases. A shared
URL with an AMD64 response can otherwise produce a `no-result` lookup warning.
It proposes the release's major/minor as `microk8s_channel`, including future
major versions, without the other dependencies' daily 05:00-08:00
Europe/Helsinki PR creation window. This window permits PR creation when hosted
Renovate runs; it does not schedule an exact execution time or enable auto-merge.
Detection happens on the hosted Renovate app's next run, not immediately on
publication. The Dependency Dashboard and PRs provide the notification; GitHub
watch/notification settings determine delivery. There is no separate Telegram
pending-version alert. Patch numbers are intentionally not pinned here.

MicroK8s PRs never auto-merge and merging does not run cluster maintenance.
Before executing, verify the corresponding numeric `/stable` track exists for
ARM64. The datasource follows latest/stable, not all named tracks; multiple
intermediate upgrades may be needed if the node falls behind. Future major
versions are proposals for review: the current upgrade tool rejects Kubernetes
2.x until its upgrade path and guards have been adapted.

The [guarded tool](roles/microk8s/files/upgrade.py) supports only a healthy
single-node Kubernetes 1.x cluster and one minor forward at a time. It locks
both backup staging and shared maintenance, requires a successful application
backup under 24 hours old and an available full recovery acceptance snapshot.
Before refreshing, it makes a fresh `microk8s dbctl` archive plus private
args/certificates/credentials archives, uploads them encrypted to Restic with
tag `cluster-upgrade`, then downloads and SHA-256 verifies each file. These
archives supplement application backups; they are not a tested full rebuild.
Cluster-upgrade snapshots are outside daily `production` retention: review
and remove obsolete ones manually only after accepting the upgrade.

A systemd oneshot continues independently of SSH. Inspect
`journalctl -u iotropolis-microk8s-upgrade.service` on failure and the root-only
`/var/lib/iotropolis-backup/cluster-upgrades/last-success.json` on success.
The tool waits for node, pods and controllers to be ready and requires unchanged
PV/PVC UIDs and specifications. Addons/CNI are not disabled or re-enabled.
On an already healthy matching version/track it performs no refresh.
The check-mode command validates Ansible inputs only, not the live tool's
preflight. A failure is explicit; never assume snap revert is a supported
Kubernetes datastore downgrade. Single-node upgrades cause a service outage.

## Automatic OS package maintenance

The `base` role configures unattended-upgrades for Ubuntu release, security,
and stable `-updates` packages, existing ESM security sources when available,
and the configured Docker stable apt repository. It does not enable backports,
proposed packages, distribution release upgrades, or new repositories.
Package holds, unattended-upgrades blacklists, phased updates, and dependency
constraints can still defer individual packages; this is not a daily
`dist-upgrade` guarantee.

Daily schedule in `node_timezone` (currently `Europe/Helsinki`):

| Time | Activity |
|---|---|
| 03:00 | Refresh apt package lists |
| 03:15 | Install eligible unattended upgrades |
| 04:45 | Reboot only if `/var/run/reboot-required` exists |

Timers do not catch up missed runs after boot. A long package transaction may
finish after 05:00; do not interrupt dpkg to enforce a hard deadline.
The separate reboot guard refuses a reboot outside 03:00-05:00 or when it
detects apt maintenance, a package operation, or a GitHub runner worker.
It also checks backup, isolated-restore and pause-recovery services, including
their `activating` state (long-running systemd oneshots are not `active`).
A deferred reboot is retried the next day. This process check is best-effort,
not an interlock with newly starting jobs. Avoid merging deployment PRs in
the maintenance window. Updates can restart services such as Docker even
without a reboot, interrupting the tunnel; a reboot interrupts the entire
single-node cluster.

Apply just this policy without running the full playbook's immediate
dist-upgrade/reboot tasks:

```bash
ansible-playbook -i inventory.yml playbook.yml --tags automatic_updates
```

Inspect `systemctl list-timers --all`, `journalctl -u apt-daily-upgrade.service`,
`journalctl -u iotropolis-maintenance-reboot.service`, and
`/var/log/unattended-upgrades/` on the Pi for results and failures.
This does not configure Telegram notifications for OS maintenance.
MicroK8s snap refreshes, container images, and Terraform deployments are
separate mechanisms and are not scheduled by this apt policy.

## API authorization

Keep the `rbac` addon enabled. Before enabling it on an existing cluster, verify
controller and backup service-account RoleBindings/ClusterRoleBindings and retain
SSH access plus the node's administrative kubeconfig for recovery. Enabling the
addon restarts the API server; workloads continue running but API requests can
fail briefly. Verify afterward that application service accounts cannot read
cluster-wide secrets and that controllers, monitoring and backups retain their
required access. Do not restore `AlwaysAllow` to work around missing permissions;
grant only the specific permissions the affected controller needs.

## Inventory

[`inventory.yml`](inventory.yml) defines the single `rpi5` host. When adding more nodes, add them here and tag with appropriate group variables.

## Adding a new node

1. Add the host to `inventory.yml`
2. Ensure SSH access works from your local machine
3. Run `ansible-playbook -i inventory.yml playbook.yml --limit <new-host> --ask-vault-pass`

## Firewall (UFW) rules

| Port | Protocol | Purpose |
|---|---|---|
| 22 | TCP | SSH |
| 80 | TCP | HTTP |
| 443 | TCP | HTTPS |
| 16443 | TCP | MicroK8s API server |
