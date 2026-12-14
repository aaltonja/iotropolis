# Node observer

Weekly, repo-owned Raspberry Pi / MicroK8s review using GitHub Copilot CLI.
Runs **on the Pi**, independent of your Mac. Prometheus/Grafana/Telegram remain
the continuous monitoring and alerting system; this is a periodic improvement
maintenance review, not incident remediation. Raw logs remain excluded.

The fixed-format Telegram sender in `notify.py` is also installed separately
for Terraform deployment notifications. Its `deploy` mode does not read
observer reports or systemd invocation state; deployment credentials and
setup are managed by the `github_runner` role. See the
[deployment guide](../../iac/k8s/terraform/README.md#automated-deployment).

## Architecture

1. A fixed, root-owned collector reads host temperature/load/disk, allowlisted
   Kubernetes node/pod fields, controller/Job/CronJob status, PVC binding,
   structured warning event metadata from the last 7d, and twelve Prometheus
   instant queries with 24h recent-use signals, 7d CPU/memory/restart trends
   and a 7d disk forecast.
   Event messages/notes are never copied; only known reason codes are retained
   (unknown reasons become `Other`). At most 200 recent warnings are included,
   with an explicit truncation flag. Kubernetes event retention may be shorter
   than 7d; event counts are cumulative, not counts within that window.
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

## Maintenance insights (without logs)

The review correlates readiness, recent restarts, structured warning events,
resource use, storage binding and scheduled-job status with repository intent.
Pod identity and creation/start times help distinguish lifetime restart totals
from current incidents. A replacement pod or a merged PR is not proof of recovery.

Each `report.json` includes:

- `summary`: current health and telemetry limitations.
- `findings`: evidence-backed observations with stable IDs and recommendations.
- `maintenance.priority_actions`: prioritized steps for a human maintainer.
- `maintenance.follow_up`: an ongoing/improving/resolved/unknown assessment for
  every distinct finding in up to seven previous reports, using current evidence.
- `proposal`: a draft-PR proposal or `null`.

If the agent omits a prior finding from `follow_up`, the runner records it as
`unknown` without evidence, flags the omission in the summary, and adds a
manual follow-up action. Duplicate or unknown finding IDs are omitted and
flagged for manual review; invalid statuses, assessments, or evidence still fail
validation.

The agent receives prior reports as well as snapshots. The wrapper retrieves
the current state of previously published observer PRs, and records the base
commit in `repository.json` for each run. Old reports without commit metadata
remain usable. PR merge status is not a deployment record: follow-up must check
observed behavior and explicitly retain uncertainty about whether a fix ran.
The history window is bounded by report retention, not permanent issue tracking.
Failure to read historical data or fetch PR status fails the run visibly.

No new Grafana credentials, log access or remediation privileges are introduced.
Actual Grafana alert history and Telegram delivery are not collected. The agent
can assess metrics and configured rules but must not claim to have checked
notifications. Successful backup jobs do not prove restore readiness.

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

Default schedule: Mondays at 06:00 Europe/Helsinki, with up to 15 minutes jitter.
This reduces Copilot usage to about four or five scheduled reviews per month;
credit consumption per review varies, so this does not guarantee Free-plan
coverage. Manual reviews consume additional credits.
Recent-use metrics cover 24h; CPU/memory/restart trends, disk forecast and
warning-event filtering cover up to 7d. Prometheus history or Kubernetes event
retention may be shorter, which is reported as incomplete telemetry. Weekly
reviews may miss intervening incidents; continuous Grafana alerts remain
essential.
`Persistent=true` catches up one missed run after boot, not every missed day.
No VS Code automation registration or running Mac is required.

## Operations and recovery

- Reports, snapshots, agent responses and PR URLs live under
  `/var/lib/node-observer/reports/<UTC-run-id>/` (private to the observer/root).
  Keep fourteen completed runs; up to seven prior snapshots provide context.
  Failed runs are retained for diagnosis and count toward retention on the next
  successful run. Check the systemd journal for failures; they are not suppressed.
  The report is the maintenance digest. Optional Telegram status notifications
  can tell you when it is ready or a run failed (see below).
  Inspect the latest completed report on the Pi:
  ```bash
  latest=$(sudo find /var/lib/node-observer/reports -mindepth 2 -maxdepth 2 -name report.json | sort | tail -1)
  if [ -n "$latest" ]; then sudo python3 -m json.tool "$latest"; else echo "No completed report yet"; fi
  ```
- Reassess usefulness after 6–8 scheduled runs. For each run, note whether it
  completed without manual recovery, whether the report suggested a useful
  action, and whether that action was taken. Use the fixed Telegram result and
  the private report/journal for evidence; disable or narrow the review if it
  keeps failing or produces no actionable maintenance value.
- The collector records unavailable sections explicitly. Fresh installations,
  absent cAdvisor/thermal metrics or insufficient seven-day Prometheus history
  can cause report-only runs. Restore telemetry before expecting automatic proposals.
  Query access uses the Kubernetes API service proxy, not a public Prometheus
  endpoint. Change `node_observer_prometheus_service` if its Service name differs.
- Reviews use `node_observer_copilot_model` (default `auto`). If the agent does
  not write `report.json`, the runner accepts only a strict JSON response as a
  fallback; otherwise it makes one bounded repair request with explicit
  permission to write in the temporary workspace. Free-form text is still
  rejected. Inspect `agent-response.txt` and `agent-repair-response.txt` if both
  methods fail. Do not pin a model based only on an API enabled-model list:
  verify it with this CLI version and token first.
- The runner retries recognized Copilot connection/rate-limit failures at most
  twice, after 5 and 15 seconds. Authentication, model-selection, report and
  hard command-timeout failures are not retried. Review-failure Telegram
  messages include a fixed, sanitized failure category; detailed diagnostics
  remain in the Pi's systemd journal and private run directory.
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

## Telegram status notifications (opt-in)

Enable `node_observer_telegram_enabled: true` in Ansible group variables and add
these values to the encrypted Ansible vault:

- `vault_node_observer_telegram_token`: a Telegram bot token.
- `vault_node_observer_telegram_chat_id`: the destination chat ID (quoted string).

You may reuse the existing Grafana bot/chat, but copy their values into the
encrypted vault manually. The observer never reads Terraform's secret tfvars.
Send a message to the bot first so it can message your chat. The existing
[Telegram setup guide](../../iac/k8s/terraform/README.md#alerting--telegram-setup)
explains how to create a bot and find the chat ID. Do not paste tokens in chat.
Redeploy the `node_observer` role after enabling notifications.

Fixed-format notifications include only:

- Completed/failed status.
- Finding count for completed reviews.
- An incomplete-telemetry indicator when applicable.
- A draft PR link when one was created.

No AI summary, finding text, priority actions, pod names, logs or exception
details are sent. A finding count is not a health verdict; inspect the report
for significance. Collector failures and review failures (including timeouts)
also trigger a separate hardened notification service through systemd
`OnSuccess`/`OnFailure`. It reads `MONITOR_SERVICE_RESULT` and
`MONITOR_INVOCATION_ID` supplied by systemd (requires systemd 251 or newer).
Each handler instance includes the triggering unit name so systemd can
unambiguously propagate its outcome.
Success and failure use distinct handler instances: sharing one between both
directives can suppress the monitor variables even for a single source unit.
Successful collection
does not send a second message. A receipt tied to the systemd invocation ID
prevents reporting an old review as the current success.

The fixed Python notifier sends directly to Telegram, with a 20-second network
timeout; it does not use Copilot credits. Delivery failures are nonzero and
visible in the notification service's journal without changing the review's
result. There is no automatic retry or delivery guarantee: network outages,
a powered-off Pi, or a service that cannot launch its notification handler can prevent
notifications. Continuous external monitoring remains necessary.
Notification credentials are root-only at rest and supplied by systemd, not put
in the agent workspace. Disabling notifications removes the unit hooks on
redeployment but leaves stored credential files on the Pi.
Use `sudo journalctl -u 'node-observer-notify@*' --since today` to inspect
delivery failures. Telegram credentials are loaded only by the separate
notification unit; the AI review service no longer receives them.

## Validation

```bash
PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s ops/node-observer -p 'test_*.py'
ansible-playbook -i os/ansible/inventory.yml os/ansible/playbook.yml --syntax-check
```

Run these from the repository root. Running Ansible inside `os/ansible` loads
its keychain-backed vault password helper, which must be restored on a new Mac.
The syntax check from the root does not need that helper or decrypt the vault.

Tests exercise sanitized collection, 7d event/metric windows, missing/non-finite
metrics, bounded transient retries and report recovery, safe failure
notifications, credential separation, report validation, forbidden edits,
stale/partial snapshots, deduplication and deterministic draft-only publication
using mocked GitHub and Copilot calls. They do not contact the Pi, GitHub or a
model.

After merging these changes into the configured base branch, redeploy the tagged
role to update the collector/runner and the 16-minute collector timeout. The
profile is loaded from GitHub on each run. These updates must ship together:
the runner now requires the profile's `maintenance` report fields.
