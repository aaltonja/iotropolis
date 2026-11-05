# Application-consistent encrypted backups

The root-owned Pi service stages persistent data locally and uploads it to the
[dedicated encrypted Restic repository](../../iac/backups/terraform/README.md).
The recovery password is also held in the user's off-node password manager.
Never publish staging contents, Restic JSON logs, database dumps or Kubernetes
Secret exports.

## Coverage and consistency

| Application | Prepared data |
|---|---|
| Nextcloud | Entire application PVC, including config, apps and photo data, plus a custom-format `pg_dump` from the PostgreSQL 17 server |
| Home Assistant | Entire PVC, copied after the application stops |
| Zigbee2MQTT | Entire PVC, copied after the application stops |
| Grafana | Entire PVC, copied after the application stops |
| Mosquitto | Actual bound PVC, copied after the application stops |

PVC hostpaths are discovered from the **bound claim**, not guessed from old
unbound PVs. Only individual volumes under MicroK8s' default-storage directory
are accepted. Kubernetes Secrets are included so certificates and credentials
can be recovered; workloads/configuration are recreated from Terraform and
Ansible. The manifest records source claims and application images.
External Nextcloud storage, unattached disks and host OS files are not covered.
Prometheus/Loki history and Redis cache are deliberately excluded to save costs.
This is not a disk image or a substitute for a fresh MicroK8s datastore backup
before a cluster upgrade.

An initial live `rsync` warms each local copy. The controller is then scaled
from exactly one replica to zero; after all matching pods stop, the final
copy and (for Nextcloud) database dump are made. Original replicas are restored
and rollout must become ready before proceeding. Each application has its own
consistent set, not one globally atomic snapshot across all applications.
The database server itself stays running. An unexpected replica count fails
closed rather than overriding another operator's scale change.

The pause is durably journaled **before** scaling. Normal exceptions/signals,
the service stop hook and the enabled boot recovery service resume interrupted
applications; the journal is retained until rollout is healthy. Power loss
still causes downtime until Kubernetes and recovery become available.

Local staging needs roughly one additional copy of the source data; a 10 GiB
free-space reserve is required. No S3 snapshot is attempted on a failed local
prepare. Uploads run after all applications are resumed, against stable staging
held by a separate whole-job lock. Restic starts with `pending-production`;
only a successful complete upload and repository metadata check promote the
snapshot to `production`. Partial/error snapshots are never treated as approved
recovery points. They remain for manual investigation and cleanup.

## Deployment and operation

```bash
cd os/ansible
ansible-playbook playbook.yml --tags restic_backup,automatic_updates
```

The backup pause/staging phase and Terraform apply share an exclusive
`/var/lib/iotropolis-maintenance/operation.lock`. The cloud upload does not hold
this lock, so it does not block deployments. The lock must exist on the node
before publishing the workflow change. Automatic reboot checks defer while
the backup service is active; manual reboots, external apt/snap operations and
uncoordinated manual applies are not interlocked. Use the same `flock` path for
manual Terraform applies. Do not change backup code or restart services while
a production backup is active.

On a new installation, keep the timer disabled until a manual backup and isolated
recovery have been checked. The current Pi passed that acceptance check and
has daily scheduling enabled:

```bash
ssh rpi5 'sudo systemctl start --no-block iotropolis-backup.service'
ssh rpi5 'sudo systemctl status iotropolis-backup.service --no-pager'
```

All wrapper commands use a positive upload cap, currently **5120 KiB/s**
(5 MiB/s, about 42 Mbit/s), increased from 4096 KiB/s for a controlled retry.
An uncapped first upload congested the node's uplink: Terraform's
S3 backend hit TLS handshake timeouts, and a separate S3 HTTP probe timed out.
After pausing that upload, the same endpoint responded in about 1.6 seconds.
The cap preserves capacity for application traffic and deployment control
requests; lower `restic_backup_upload_limit_kib` if the uplink is slower.
An upload speed test on another device does not establish the Pi's available
bandwidth. DNS timeouts and high gateway latency must be investigated separately;
raising the cap does not fix those connectivity problems.
An initial 50–100 GB upload can take several hours; subsequent transfers
normally send only new chunks. This does not change S3 storage pricing.
Missing/invalid rate configuration fails closed, not as an unlimited transfer.

Inspect private details on the Pi:

- `/var/lib/iotropolis-backup/last-success.json`: last complete job, not proof
  of restore or a freshness alarm.
- `/var/lib/iotropolis-backup/restic-backup.jsonl`: private Restic progress.
- `journalctl -u iotropolis-backup.service`: staging and service errors.
- `sudo /usr/local/sbin/iotropolis-restic snapshots --tag production`.

If a workload remains paused, inspect the journal and run
`sudo systemctl start iotropolis-backup-recover.service`. Do not delete the pause
journal to suppress a recovery error. Both backup and recovery failures trigger
fixed-format Telegram status using the existing vault-managed bot; no filenames,
file contents or exception text are sent. Delivery failure is explicit.
Routine successful backups are silent; manual full restore tests still report
their success/failure, since they are infrequent acceptance operations.

## Independent freshness alert

The [GitHub-hosted workflow](../../.github/workflows/backup-freshness.yml) checks
every six hours, at minute 17, and can be dispatched manually. It does not depend
on the Pi, its tunnel, or its monitoring pods being online. After a successful
upload, repository check and retention, the Pi overwrites one private, nonsecret
S3 heartbeat (`monitoring/backup-success`). Publication failure fails the backup;
local success is recorded only after the heartbeat publication succeeds.

The checker uses S3's `LastModified`, not the Pi clock or an untrusted future
timestamp, and fails if it is more than **36 hours** old, missing, or unreadable.
It opens one GitHub incident and sends Telegram on the first failure; repeated
checks do not resend while the delivered incident remains open. A delivery
failure is retried on the next failed check. Recovery closes the incident
without a Telegram success message. GitHub's own workflow notifications depend
on account settings. Scheduled GitHub jobs may be delayed; detection is normally
36-42 hours after the last success, not an exact 36-hour deadline.

AWS access uses GitHub OIDC, restricted to this repository's `main` branch.
The role can only read that single heartbeat, not list/read Restic data or
write/delete anything. Any trusted main-branch workflow with OIDC permission
can assume this read-only role. Configure repository variables
`BACKUP_FRESHNESS_ROLE` / `BACKUP_FRESHNESS_BUCKET` from the storage Terraform
outputs, and secrets `BACKUP_ALERT_TELEGRAM_TOKEN` / `BACKUP_ALERT_TELEGRAM_CHAT`
from the existing vault bot credentials. No AWS long-lived key goes to GitHub.
This is not monitoring of GitHub itself: a GitHub outage/disabled schedule,
AWS outage or Telegram outage can prevent or delay notification. An external
heartbeat proves the wrapper completed, not full recoverability or immutable
protection.

After isolated recovery passes, set `restic_backup_schedule_enabled=true` and
reapply the tagged role. This enables daily **00:30 Europe/Helsinki** runs
(no catch-up after boot) and retention: **7 daily, 4 weekly, 3 monthly** per
host/path group, tagged `production`. Counts overlap and are not a promise of
14 separate snapshots on a new repository. Unreferenced data is pruned weekly
on Sunday UTC, repacking at most 1 GiB per run to limit network/storage churn.
Expired snapshots can therefore leave billed chunks until weekly pruning
reclaims them. Retention excludes bootstrap and failed/pending snapshots.
`--keep-tag recovery-accepted` additionally preserves successfully restored
snapshots independently of their age. This deliberately keeps the upgrade
preflight's tested recovery point available. Restic rewrites snapshot IDs when
tags change, so the restore checker resolves and records the new ID only after
the pin is confirmed. Pins accumulate only on manual full acceptance tests;
after a newer test succeeds and its receipt is saved, manually review/remove
`recovery-accepted` from obsolete snapshots to release that storage. Never unpin
the snapshot referenced by the current acceptance receipt. Removing a tag also
rewrites the old ID; ordinary retention can subsequently reclaim that point.
Investigate pending snapshots and remove them only after a healthy replacement
is verified. The legacy CronJobs, script ConfigMaps, dedicated backup RBAC and
Kubernetes AWS Secrets have been retired through Terraform, along with their
image build, image scan and Renovate rule. Old S3 objects are not bulk-deleted:
the legacy bucket's existing 30-day expiration remains in effect.

The full production restore completed on **2026-11-04 at 23:44 Europe/Helsinki**:
**48,090** file hashes, **two** SQLite checks, and an isolated PostgreSQL import
with **127** public tables passed. Temporary restore data and its namespace were
removed. Acceptance receipts are retained; completed verbose transfer/test logs
may be removed while both services are inactive. Staging and Restic cache are
working data for incremental backups, not temporary restore leftovers.

## Isolated full recovery test

After the first production backup completes, run:

```bash
ssh rpi5 'sudo systemctl start --no-block iotropolis-backup-restore-check.service'
```

The test holds the whole-job lock to keep staging stable, downloads the entire
approved production snapshot into a private temporary directory, and compares
every staged file's SHA-256. It also checks restored HA/Grafana SQLite files
and imports the PostgreSQL dump into a disposable PostgreSQL 17 pod with an
emptyDir, no service-account token, no network listener, and deny-all network
policy. No production files or databases are overwritten. The namespace and
temporary files are removed on normal completion/failure. A forced kill/power
loss can leave an isolated test namespace; inspect before targeted cleanup.
The test does not boot the recovered applications or rebuild the whole node.

This needs another full local copy plus a 10 GiB reserve and downloads roughly
the stored data volume (currently about 44 GB). Applicable S3 internet-transfer
charges/free allowances apply; these are separate from monthly storage costs.
It is a manual acceptance check, not a daily full download. A successful result
is recorded in `/var/lib/iotropolis-backup/last-restore-check.json`. Inspect
private `restore-files.log` / `restore-database.log` and the test service journal
on failure; they must never be published.
Restore success/failure now sends a separate fixed-format Telegram notification
with the test's limitations; no file names, database data or log details are sent.
The restore service uses a 1.5 GiB soft memory limit and a 2 GiB hard limit.

Run tests without cloud or cluster credentials:

```bash
python3 -m unittest discover -s ops/backups -p 'test_*.py'
```
