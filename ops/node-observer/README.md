# Node observer

Daily, repo-owned Raspberry Pi / MicroK8s review using GitHub Copilot CLI.
Runs **on the Pi**, independent of your Mac. Prometheus/Grafana/Telegram remain
the continuous monitoring and alerting system; this is a periodic improvement
review, not incident remediation.

## Architecture

1. A fixed, root-owned collector reads host temperature/load/disk, allowlisted
   Kubernetes node/pod fields, and nine Prometheus instant queries with 24h
   usage/restart aggregates and a 7d disk forecast.
2. A separate `node-observer` user runs the review, without sudo, Docker or
   MicroK8s group membership. Systemd hides live cluster credentials and makes
   the filesystem read-only except its own state directory.
3. The wrapper clones the configured base branch and copies only allowlisted
   tracked configuration into a temporary agent workspace. Vaults, kubeconfigs,
   tfvars, state, logs, Git credentials and MCP configuration are not copied.
   Copilot sees file tools only: no shell, network tools or built-in MCP servers.
4. The agent writes a structured report and optionally edits existing
   configuration plus related documentation. The wrapper rejects unexpected
   files, symlinks, deletions, forbidden edits, missing evidence, and proposals
   larger than ten files / 200 KB. It requires a README update.
5. The wrapper (not the model) commits, pushes a unique `node-observer/` branch
   and creates **one draft PR**. An existing open observer PR blocks another.
   Partial telemetry blocks publication, but still permits a report.

The wrapper never applies configuration, merges PRs, or executes agent-produced
code. Only `git diff --check` runs automatically; review IaC, run validation and
check for secrets before merging drafts. Tool permissions are defense in depth,
not a replacement for the OS boundary. Copilot inference is cloud-hosted, not
local: allowlisted configuration and health data are processed by Copilot.
Do not add secrets to tracked configuration or to health fields.

## Setup

Requires Ubuntu ARM64 on the Pi with systemd `LoadCredential` support, working
MicroK8s, the repository's Prometheus deployment, internet access and a Copilot
subscription. The role installs `git`, `gh`, Python and a checksum-pinned
Linux ARM64 Copilot CLI release.

1. Merge this setup into the configured base branch (`main` by default).
   Scheduled runs load the agent from that branch, not your Mac's checkout.
2. Create two **fine-grained** PATs, preferably for a dedicated bot:
   - Copilot token: account **Copilot Requests** permission, associated with an
     account entitled to Copilot. No repository write permission is needed.
   - GitHub token: restricted to `aaltonja/iotropolis`, **Contents: read/write**,
     **Pull requests: read/write** and required metadata access. No Actions,
     administration, or workflow write permissions.
   Keep human approval/branch protection on `main`; never grant bypass.
3. From the repository root, edit the encrypted vault:
   ```bash
   ansible-vault edit os/ansible/group_vars/all/vault.yml
   ```
   Add `vault_node_observer_copilot_token` and
   `vault_node_observer_github_token` inside the encrypted file.
   Keep a recoverable copy of the vault password in your password manager.
4. Set `node_observer_enabled: true` in `group_vars/all/vars.yml`, then deploy:
   ```bash
   ansible-playbook -i os/ansible/inventory.yml os/ansible/playbook.yml --tags node_observer --ask-vault-pass
   ```
5. On the Pi, verify and run a first review:
   ```bash
   sudo systemctl list-timers node-observer.timer
   sudo systemctl start node-observer.service
   sudo journalctl -u node-observer-collect.service -u node-observer.service --since today
   sudo ls /var/lib/node-observer/reports/
   ```
   Inspect the latest `report.json` and any draft PR. Runs perform cloud inference
   and may create drafts. Enabling the timer permits scheduled/catch-up runs;
   do not enable it until you are ready for that.

Default schedule: 06:00 Europe/Helsinki daily, with up to 15 minutes jitter.
`Persistent=true` catches up one missed run after boot, not every missed day.
No VS Code automation registration or running Mac is required.

## Operations and recovery

- Reports, snapshots, agent responses and PR URLs live under
  `/var/lib/node-observer/reports/<UTC-run-id>/` (private to the observer/root).
  Keep fourteen completed runs; up to seven prior snapshots provide context.
  Failed runs are retained for diagnosis and count toward retention on the next
  successful run. Check the systemd journal for failures; they are not suppressed.
- The collector records unavailable sections explicitly. Fresh installations,
  absent cAdvisor/thermal metrics or insufficient Prometheus history can cause
  report-only runs. Restore telemetry before expecting automatic proposals.
  Query access uses the Kubernetes API service proxy, not a public Prometheus
  endpoint. Change `node_observer_prometheus_service` if its Service name differs.
- Group variables, inventory, observer code and GitHub workflows are read-only
  to the proposal pipeline; suggestions about them remain in reports.
- Review and merge/close a pending observer draft before the next proposal.
  If publication fails after push, the journal shows the error; inspect the
  orphan `node-observer/` branch before deleting it manually.
- Disable by setting `node_observer_enabled: false` and reapplying the role.
  This stops/disables the timer and services, retaining reports and credentials.
  Emergency pause: `sudo systemctl disable --now node-observer.timer`.
- Rotate vault tokens before expiry and redeploy; systemd reads credentials
  afresh each run. Plaintext token files on the Pi are root-only; they never
  belong in Git. Limit access to the Pi and its backups.
- To recover after losing the Mac: clone the repo on a new machine, restore
  SSH access and the vault password, and run the tagged Ansible deployment.
  If the Pi survived, the timer is already running. If rebuilding the Pi,
  restore the cluster/Prometheus first; the observer cannot monitor a dead Pi.
  Your existing external alerting is still essential.
- Update CLI version **and** Linux ARM64 SHA-256 together, then redeploy.
  Review CLI permission changes before updating.

## Validation

```bash
PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s ops/node-observer -p 'test_*.py'
ansible-playbook -i os/ansible/inventory.yml os/ansible/playbook.yml --syntax-check
```

Run these from the repository root. Running Ansible inside `os/ansible` loads
its keychain-backed vault password helper, which must be restored on a new Mac.
The syntax check from the root does not need that helper or decrypt the vault.

Tests exercise sanitized collection, missing/non-finite metrics, credential
separation, report validation, forbidden edits, stale/partial snapshots,
deduplication and deterministic draft-only publication using mocked GitHub and
Copilot calls. They do not contact the Pi, GitHub or a model.
