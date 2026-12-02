# iotropolis — Kubernetes Terraform

Deploys the full homelab stack onto a single-node MicroK8s cluster.

## Prerequisites

- MicroK8s running with `dns`, `storage`, `metallb` add-ons enabled
- `kubectl` and `helm` installed locally
- A valid kubeconfig at `~/repos/omat/iotropolis/iotropolis.yaml`
- Terraform >= 1.10
- The AWS `iotropolis` profile must be able to read and write the configured state object and create, read, and delete its `.tflock` object in the S3 backend.

## Usage

```bash
cd iac/k8s/terraform
terraform init
terraform apply -var-file=env.tfvars
```

The S3 backend uses Terraform's native lockfile (`use_lockfile = true`) to serialize state operations. For the configured state key, the AWS principal needs `s3:GetObject`, `s3:PutObject`, and `s3:DeleteObject` on `k8s/terraform.tfstate.tflock`, in addition to the permissions needed to access the state object. Keep locking enabled; do not use `-lock=false` or force-unlock to work around contention. After changing backend configuration, run `terraform init -reconfigure` from this directory and resolve any AWS permission errors before planning or applying.

## Automated deployment

### Sequential Nextcloud major maintenance

Never merge a direct 33 to 35 image change: Nextcloud does not support skipping
major versions or downgrading an upgraded database. Use the latest maintenance
release of the current major, then **34.0.5**, verify it, then **35.0.2**.
Both Apache images must be pinned to their verified multi-platform digest and
include ARM64. The official images provide their own compatible PHP runtime;
the host's Python/Ubuntu and PostgreSQL 17 remain unchanged.
The startup probe allows up to roughly 15 minutes for entrypoint migrations
before liveness checks apply; Helm waits up to 20 minutes. Prefetch the pinned
image first so download time does not consume that maintenance allowance.

Before each major transition, complete a fresh application-consistent encrypted
backup and retain its snapshot outside ordinary daily retention. During this
maintenance, move the pre-transition snapshot from tag `production` to
`pre-nextcloud-35-from33` / `pre-nextcloud-35-from34` under the backup job lock.
These are rollback points, **not** newly restore-tested acceptances; do not
give them `recovery-accepted`. Production retention intentionally ignores them.
Keep the existing accepted recovery snapshot and off-node repository password.
Review/retire these extra snapshots only after acceptance of the new version.

Wait for each apply and `/status.php`/`occ status` to show the intended version,
maintenance off and no DB upgrade needed. Run `php -f cron.php` as `www-data`
at least three times between majors and verify background migration completion
before proceeding. Check enabled app compatibility, WebDAV read/write round-trip,
login endpoint and existing PVC identities. The official image entrypoint runs
the application upgrade; never force unsupported apps or reset the database.
If rollback is needed, restore matching files/config and PostgreSQL data with
the old image, rather than only reverting its tag. After the final upgrade,
complete another backup and leave routine updates/alerts enabled.

### Grafana chart 14 maintenance

Charts 13/14 introduce the default distroless image, read-only root filesystem,
an `emptyDir` for `/tmp`, and values-schema validation. Render with the existing
private values before upgrading; do not bypass schema errors. This deployment
uses native provisioned alerting/datasources and the persistent `/var/lib/grafana`
volume, not Docker entrypoint `GF_*__FILE` or `GF_INSTALL_PLUGINS` conventions.
Keep the PVC and verify `/api/health`, datasources, dashboards and provisioned
alerts afterwards. Do not rely on a shell being present in a distroless image.

### Loki chart 21 maintenance

Chart 21 uses strict top-level values validation. The former disabled `minio`
and `selfMonitoring` blocks must be removed, not passed as `enabled: false`.
This cluster keeps Monolithic mode, local filesystem/TSDB v13, the existing
`storage-loki-0` PVC, one replica and no gateway/caches/canary. Do not replace
the StatefulSet/PVC to bypass an immutable-field error; compare the rendered
selector, serviceName, podManagementPolicy and volumeClaimTemplates first.
Major chart numbers do not imply that Loki data may be discarded.

For Renovate provider updates, review release/migration notes, the provider
constraint and generated lockfile together, then obtain a private real plan
before merging. PR `validate` does not use cluster/state credentials and is not
a production plan. Unexpected deletes/replacements must be investigated before
merge, since this root applies automatically afterwards. Lock provider packages
for `darwin_arm64`, `linux_arm64` and `linux_amd64`; do not hand-edit hashes or
disable state locks. State/plan files can contain secrets and must stay private.
The [provider update checklist](../../backups/terraform/README.md#provider-update-checklist)
describes the review/state-recovery precautions; its manual apply commands apply
only to the separate backup root. Do not run a manual Kubernetes apply alongside
the runner. Kubernetes deployment checks must also cover workload readiness,
unchanged PVC identities and ingress reachability.

### MetalLB L2-only backend

The load-balancer module uses `IPAddressPool` and `L2Advertisement`, not BGP.
It explicitly disables the chart's default `frrk8s.enabled` backend; the MetalLB
controller and speaker still provide L2 address allocation/advertisement.
FRR-K8s is unnecessary here, and its bundled host-network statuscleaner uses
port 19443 with a default surge rollout that deadlocks on a single node.
Increasing the Helm timeout does not resolve that port conflict. Disabling the
backend removes its workloads/webhook resources; Helm may retain its CRDs.
Do not enable BGP without reviewing this override and its rollout requirements.

### Deployment workflow

Terraform changes merged to `main` are automatically applied by
`.github/workflows/terraform-apply.yml` on the Raspberry Pi's self-hosted
GitHub Actions runner. The workflow runs only when a pull request changing
files under this Terraform directory is merged into `main`; it does not run
for open or unmerged PRs, or for direct pushes. Terraform formatting,
initialization without the backend, and validation run for pull requests on
GitHub-hosted runners without cluster or state access for every PR targeting
`main`, including documentation-only PRs, so this check can later be required
without path-filtered runs blocking merges. The PR checks do not produce a
production plan. These checks are not AI reviews and do not automatically
approve or merge Renovate PRs.

Deploy jobs are serialized without cancelling an active apply. Each job checks
out the latest `main` when it starts, not the triggering PR's older commit, so
queued events and reruns do not roll the cluster back to an older revision.
Pending jobs may be coalesced by GitHub concurrency handling; this is desired
state convergence, not a guarantee of deploying every individual merge.
Direct pushes do not trigger deployment, but their contents are included in
the next merged-PR deployment of `main`.

Before enabling the runner:

1. Protect `main` in GitHub where the subscription permits it. This private
   repository's current plan does not enforce branch protection or rulesets.
   Until that changes, restrict repository/App/token write access and manually
   review every merge, especially workflow changes. This is a convention, not
   enforced access control: any writer can change workflows to target the
   runner and access its deployment credentials. Runner labels are routing,
   not authorization.
2. Register a repository-scoped runner on the Pi with the labels
   `self-hosted`, `linux`, `ARM64`, and `iotropolis-deploy`. Run it as a
   dedicated, unprivileged OS user, not as root. Do not use this runner for
   pull-request workflows or other untrusted jobs. Keep its registration
   credentials out of the repository.
3. Configure the runner user's AWS `iotropolis` profile with access limited
   to the Terraform state object and its lock object, as described above.
   Include bucket listing permissions restricted to the state prefix if
   required by the backend, and KMS permissions if using a customer-managed
   encryption key.
4. Create `~/.config/iotropolis/env.tfvars` with restrictive permissions and
   place the required environment values there. Set `kubeconfig_path` in that
   file to a kubeconfig readable by the runner user. Keep both files outside
   the checkout and never commit them. Terraform still needs permissions to
   manage all configured cluster resources, so protect access to the runner
   and its OS account accordingly.
5. Confirm the runner is online and that a reviewed PR's Terraform validation
   passes before merging a Terraform change.

### Install and register the Pi runner

The opt-in Ansible `github_runner` role supports Ubuntu 24.04 on ARM64.
It installs a checksum-verified initial runner, a dedicated `github-runner`
account, Terraform 1.17.1 at `/usr/local/bin/terraform`, and
`iotropolis-runner.service`. Terraform uses a checksum-verified ARM64 archive
in a root-owned versioned directory under `/opt/terraform`; keep its Ansible
version and checksum aligned with both Terraform workflows.
It does not register with GitHub or provision AWS/kubeconfig/Terraform secrets.
The current Pi configuration enables the service and Telegram credentials;
on a fresh host explicitly keep the service disabled until registration and
deployment credentials are ready. Existing runner binaries are
left intact so normal GitHub runner self-updates are not downgraded.

From `os/ansible`, install only this role:

```bash
ansible-playbook -i inventory.yml playbook.yml --tags github_runner \
  -e github_runner_enabled=true -e github_runner_service_enabled=false --ask-vault-pass
```

In GitHub, open **Settings > Actions > Runners > New self-hosted runner** and
select Linux ARM64. The archive is already installed by Ansible. Connect to
the Pi and open a temporary shell as the runner user:

```bash
sudo -u github-runner -H /bin/bash
cd /var/lib/github-runner/runner
./config.sh --url https://github.com/aaltonja/iotropolis \
  --name iotropolis-pi --labels iotropolis-deploy --work _work
exit
```

Enter GitHub's short-lived registration token at the interactive prompt; do
not paste tokens into chat, command-line arguments, tracked files, or shell
history. Keep automatic runner updates enabled. Do not run `svc.sh install`:
Ansible already owns the systemd service.

Provision the AWS `iotropolis` profile under `/var/lib/github-runner/.aws`,
the Terraform variables under
`/var/lib/github-runner/.config/iotropolis/env.tfvars`, and a separate
kubeconfig under that same configuration directory. All secret files must
belong to `github-runner:github-runner` with mode `0600`; directories use
`0700`. Do not reuse the observer's credentials or grant the runner sudo,
Docker socket, or MicroK8s group access. This role does not install AWS CLI;
Terraform can use static profile credentials directly. Profiles using
`credential_process` require the corresponding executable to be installed.
Do not copy a personal, interactive SSO session as unattended authentication.

Before starting the runner, inspect GitHub Actions for queued deploy jobs:
cancel any runs that must not apply immediately when a runner comes online.
Verify the production plan manually as the runner user before the first
automatic apply, with the same Terraform version as the workflow and the
runner's variables. Keep plan output local; it can contain sensitive values.
Do not enable the runner until reviewed workflows are on `main`.

The initial Pi-side check with Terraform 1.17.1 passed backend initialization,
validation, and a production plan with no changes. The lock file includes the
`gavinbunney/kubectl` Linux ARM64 package hash verified by
`terraform providers lock -platform=linux_arm64`; retain this hash for Pi
validation with `-lockfile=readonly`. This check did not run apply or start
the runner service.

Then set both `github_runner_enabled` and `github_runner_service_enabled` to
`true` in `os/ansible/group_vars/all/vars.yml` and run the tagged playbook again.
Verify `sudo systemctl status iotropolis-runner.service --no-pager` on the Pi
and confirm that GitHub shows the runner as **Idle**. This starts a persistent
service; your local computer does not need to stay on.

The service caps CPU at one core and memory at 2 GiB to limit contention with
the cluster; exceeding the memory limit can interrupt an apply. These limits
and its separate OS account are not a sandbox against malicious workflows.
To stop new jobs, disable the deploy workflow in GitHub and stop the service
on the Pi. Avoid stopping during an apply; first check the active job.
Setting `github_runner_enabled: false` and rerunning the tagged playbook also
stops/disables the service, but leaves registration and secrets on disk.
Unregister the runner in GitHub if retiring the deployment.

After a Terraform change is merged, the runner initializes the S3 backend with
locking enabled, validates the configuration, then runs `terraform apply
-auto-approve` with parallelism limited to two operations. Terraform output is
redirected to private local logs under
`~/.local/state/iotropolis/deployments/<run-id>-<attempt>/`, alongside the
applied source commit. Failed commands explicitly fail the Actions job without
publishing their potentially sensitive output. These logs are not uploaded
as artifacts; periodically remove old deployment log directories on the Pi
after investigation, since they are retained until manually removed.
Before these steps, the workflow waits up to 20 minutes for the shared
`/var/lib/iotropolis-maintenance/operation.lock`, provisioned by either the
runner or backup Ansible role. Application-consistent backup staging holds
the same lock; the subsequent S3 upload does not. Missing lock permissions or
a timeout fail the deployment explicitly. Manual applies must use the same
`flock` path to participate; Terraform's S3 state lock alone does not coordinate
with backup pauses.
An `always()` step sends a fixed-format Telegram success/failure/cancellation
notification with the Actions run link using the root-owned notifier installed
by the `github_runner` Ansible role. It reuses the existing encrypted vault
Telegram settings via separate mode-0600 runner-owned copies, not GitHub
secrets or observer credentials-directory access. No Terraform output,
application logs, or PR text is sent. Delivery errors explicitly fail the job;
an earlier apply failure remains failed even if notification delivery succeeds.
Set `github_runner_telegram_enabled=false` and rerun the role to remove the
notification credentials and skip sending. A powered-off Pi, offline runner,
forcibly terminated job, or network outage may prevent notification entirely;
this is not independent uptime monitoring.
A successful apply means Terraform completed; it does not
guarantee that every application is healthy or that a backup can be restored.
Review the Actions result and follow the relevant post-deployment checks below
for application or storage changes. A failed or interrupted apply may leave
some resources updated; inspect the state and cluster before retrying. Do not
disable state locking or force-unlock to recover.

The dependency lock file selects Helm provider **3.3.0**. Its update from 3.1.1
was checked with `terraform init -lockfile=readonly`, `terraform validate` and a
full production plan on 2026-10-22; the plan reported no changes, so no apply was
needed. After pulling provider lock updates, run `terraform init` locally before
planning. Provider updates do not themselves upgrade charts or restart pods.

### Kubernetes provider 3.4 and versioned resources

The Kubernetes provider update from 2.38.0 to 3.4.0 also replaces deprecated
`kubernetes_namespace`, `kubernetes_secret`, `kubernetes_persistent_volume` and
`kubernetes_persistent_volume_claim` declarations with their `_v1` equivalents.
Resource configuration and secret contents are unchanged.

Namespace `moved` blocks preserve existing object identities and require no
re-import. Keep these blocks for states that have not yet migrated.
The other three resource types do not support cross-type moves in this provider.
Their `removed` blocks explicitly use `destroy = false`: they forget the old
state addresses without deleting Kubernetes objects.

**An existing state using the old secret or volume addresses needs imports in
the same migration plan.** Before its first apply, create a temporary
`legacy-v1-imports.tf` in this directory with the following blocks. These IDs
match the production deployment; adjust namespaces and names for other clusters.
Do not use these imports for a fresh installation.

```hcl
import {
  to = module.mqtt.kubernetes_persistent_volume_v1.mosquitto_data
  id = "mosquitto-data"
}
import {
  to = module.mqtt.kubernetes_persistent_volume_claim_v1.mosquitto_data_claim
  id = "mqtt/mosquitto-data"
}
```

Run `terraform init -lockfile=readonly`, `terraform validate` and a full plan
with the normal variables and state locking. Review the plan before applying:
there must be no creates, destroys or replacements. The migration can include
one-time in-place namespace/Role normalization of omitted metadata maps from
`{}` to `null`, plus the imported Opaque secrets' provider-only
`wait_for_service_account_token` default from `null` to `true`. The latter does
not grant token access or change secret data. Confirm that secret data and
volume specifications remain identical.

After applying the reviewed saved plan, remove the temporary imports file and
confirm that a new full plan reports no changes. Retain the `removed` blocks
as protection against deleting objects from older states. Do not remove and
re-import resources merely to hide unexplained plan differences.

Production migration was completed on 2026-10-22 using Kubernetes provider
**3.4.0**, with Helm **3.3.0** retained. The reviewed plan applied 5 imports,
15 in-place updates, no additions and no destroys. Before/after comparisons
confirmed unchanged object UIDs, secret payload hashes, PV/PVC specifications,
Role rules, pod identities, readiness and restart counts. Backup pod-list/exec
permissions remained available; the Nextcloud application account was still
denied secret reads. Public application endpoints responded successfully.
The temporary imports were removed, validation passed without deprecation
warnings and the final full plan reported no changes.

## Configuration — env.tfvars

All secrets and environment-specific values go in `env.tfvars` (not committed to git).

| Variable | Description |
|---|---|
| `kubeconfig_path` | Path to kubeconfig |
| `lb_reserved_ip` | MetalLB IP for the Traefik load balancer |
| `traefik_namespace` | Namespace for the Traefik Gateway controller |
| `traefik_release_name` | Helm release name for Traefik |
| `root_domain` | Base domain (e.g. `iotropolis.fi`) |
| `cloudflare_dns_api_token` | Cloudflare API token for cert-manager DNS-01 challenge |
| `acme_email` | Email for Let's Encrypt registration |
| `grafana_admin_password` | Grafana `admin` user password |
| `telegram_bot_token` | Telegram bot token for alert notifications (see below) |
| `telegram_chat_id` | Telegram chat ID to send alerts to (see below) |
| `zigbee_permit_join` | Allow new Zigbee devices to join (`true`/`false`) |
| `z2m_mqtt_password` | MQTT password for Zigbee2MQTT |
| `z2m_gui_auth_token` | Auth token for Zigbee2MQTT web UI |
| `homeassistant_mqtt_password` | MQTT password for Home Assistant |
| `nextcloud_admin_password` | Nextcloud admin password |
| `nextcloud_db_password` | PostgreSQL password for Nextcloud |
| `nextcloud_redis_password` | Redis password for Nextcloud caching |

## Alerting — Telegram setup

Alerts fire from two sources, both evaluated by Grafana and routed to Telegram via the same contact point and message template:
- **Grafana / Prometheus** — infrastructure alerts (disk, memory, CPU, pod crashes, SSL expiry) querying the Prometheus datasource
- **Grafana / Loki** — log-based alerts (error/exception/fatal log lines via Loki)

All alerts are routed to Telegram via a provisioned Grafana contact point with a custom HTML message template. Each notification includes a severity icon, summary, relevant labels (namespace/pod/node/instance), the current metric value, and a direct link to Grafana's alert list using the Cloudflare tunnel URL (`https://monitoring.<root_domain>`).

### First-time setup

1. Create a Telegram account at https://telegram.org
2. Open `@BotFather` in Telegram, send `/newbot`, follow prompts → get **bot token**
3. Send any message to your new bot
4. Get your **chat ID**:
   ```bash
   curl -s "https://api.telegram.org/bot<TOKEN>/getUpdates" \
     | python3 -c "import sys,json; d=json.load(sys.stdin); print(d['result'][0]['message']['chat']['id'])"
   ```
5. Add both values to `env.tfvars`:
   ```hcl
   telegram_bot_token = "123456789:ABCdef..."
   telegram_chat_id   = "987654321"
   ```
6. Run `terraform apply -var-file=env.tfvars`

### Alert rules

| Alert | Trigger |
|---|---|
| `High Disk Usage` | Root filesystem < 20% free for 5m |
| `High Memory Usage` | Memory > 85% for 10m |
| `High CPU Load` | CPU idle < 10% for 15m |
| `Node Disk Pressure` | Kubernetes node reports DiskPressure |
| `Pod Crash Looping` | Pod restarting frequently |
| `Pod Not Ready` | Pod in Failed/Unknown phase for 5m |
| `Endpoint Down` | Blackbox probe failure for 2m |
| `mTLS Protection Check Failed` | Certificate-free probe fails to return HTTP 403, or its scrape fails, for 2m |
| `Slow Endpoint Response` | Response time > 3s for 5m |
| `SSL Certificate Expiring Soon` | TLS cert expires within 14 days |
| `Pod Error Logs` | > 5 error/exception lines in 5m |
| `Pod Fatal/Panic Logs` | Any fatal/panic log line |

### Public monitoring probe with mTLS

The public `https://monitoring.<root_domain>` and `https://z2m.<root_domain>`
endpoints use the Blackbox Exporter `http_2xx_mtls` module, sharing the
`blackbox-monitoring-mtls` Secret. Home Assistant and Nextcloud retain
`http_2xx` without a client certificate. The existing job and instance labels
are preserved so dashboards and alerts continue to use the same series. Both
modules verify server TLS.

Before applying this configuration, create the `blackbox-monitoring-mtls` TLS
Secret in the existing `monitoring` namespace using a dedicated Cloudflare
client certificate. Keep the PEM files outside the repository:

```bash
set -o pipefail
kubectl --kubeconfig ~/repos/omat/iotropolis/iotropolis.yaml -n monitoring \
  create secret tls blackbox-monitoring-mtls \
  --cert="$HOME/Desktop/pi.pem" --key="$HOME/Desktop/pi.key" \
  --dry-run=client -o yaml \
  | kubectl --kubeconfig ~/repos/omat/iotropolis/iotropolis.yaml \
      -n monitoring apply --server-side -f -
```

The Secret is managed outside Terraform: only its name is passed to the
Blackbox Exporter module through `mtls_client_secret_name`. Do not put its
contents in Terraform variables, state, Helm values, Git, or chat. Back up the
credential securely; a fresh cluster needs the Secret recreated before rollout.
Without the Secret, the exporter cannot mount its certificate volume.

The chart mounts the Secret read-only, with permissions limited to the exporter
user/group. Prometheus selects the module with a per-target `__param_module`
label via `blackbox_target_modules`. The private key is not mounted into
Prometheus or used for endpoints assigned to `http_2xx`.

Cloudflare hostname mTLS and enforcement rules are managed separately from
Terraform. Enable mTLS for each protected hostname and ensure its enforcement
rule rejects missing, invalid, or revoked client certificates. If rules restrict
certificate fingerprints, authorize the shared exporter certificate for both
monitoring and Z2M. Deploying a probe that presents a certificate does not by
itself require clients to present certificates at Cloudflare.

Review a normal Terraform plan before applying. After rollout, verify the actual
exporter returns `probe_success 1` for both public monitoring and Z2M URLs using
`http_2xx_mtls`, Home Assistant and Nextcloud still use `http_2xx`, and a request
without a client certificate to each protected hostname is blocked after
Cloudflare enforcement is enabled. The existing certificate-expiry alert checks
the server certificate, not this client certificate: track the client expiry
and renew before it expires.

#### Continuous certificate-free protection checks

The separate Prometheus job `blackbox-mtls-denial` probes both entries in
`local.mtls_endpoints` without a client certificate using `http_403`. It accepts
only HTTP 403, does not follow redirects, and verifies server TLS. HTTP 200,
redirects, other status codes, and connection failures fail this check.
Authenticated availability checks remain in `blackbox-http`; existing uptime,
latency, and server-certificate alerts are scoped to that job.

Grafana's critical `mTLS Protection Check Failed` alert fires after 2 minutes
of a failed denial probe or failed scrape, through the existing Telegram
notification route. Missing all data and query errors remain explicit Grafana
NoData/Error states. Inspect both
`probe_success{job="blackbox-mtls-denial"}` and
`probe_http_status_code{job="blackbox-mtls-denial"}` when troubleshooting.
Passing denial probes report `probe_success 1` with HTTP status 403.

These probes must originate from a Finnish egress IP allowed by the separate
country rule. Otherwise that rule can return 403 and mask missing mTLS
enforcement. Even from Finland, another WAF rule can produce 403: this check
proves denial, not which rule caused it. Use Cloudflare Security Events to
attribute blocks. A controlled non-Finnish test with a valid client certificate
is needed to verify the country restriction separately.

Deployed and verified on 2026-10-28: Prometheus recorded HTTP 403 and
`probe_success 1` for both denial targets, while fresh authenticated probes
returned HTTP 200 and `probe_success 1`. A control probe using `http_403`
against Home Assistant's HTTP 200 response correctly returned `probe_success 0`.
Grafana provisioned the protection alert and evaluated it as healthy/inactive.

#### Renewal and planned rotation

1. Check the current client certificate's expiry and record its SHA-256
   fingerprint for identification (neither command prints the private key):

   ```bash
   openssl x509 -in "$HOME/Desktop/pi.pem" -noout -dates -fingerprint -sha256
   ```

2. Issue a replacement client certificate in Cloudflare under **SSL/TLS >
   Client Certificates**. If an enforcement rule allows specific fingerprints,
   authorize the replacement too. Store the new certificate and key securely.
3. Test the replacement against the public login page before uploading it:

   ```bash
   curl --cert "$HOME/Desktop/pi.pem" --key "$HOME/Desktop/pi.key" \
     --output /dev/null --write-out 'HTTP %{http_code}\n' \
     --max-time 30 https://monitoring.iotropolis.fi/login
   ```

   Expect HTTP 200. Also test `https://z2m.iotropolis.fi` with the replacement.
   Adjust file paths if the replacement has different names.
4. Rerun the Secret creation/update command above with the replacement files.
   Restart the exporter to ensure it loads the new credential:

   ```bash
   kubectl --kubeconfig ~/repos/omat/iotropolis/iotropolis.yaml -n monitoring \
     rollout restart deployment/blackbox-exporter-prometheus-blackbox-exporter
   kubectl --kubeconfig ~/repos/omat/iotropolis/iotropolis.yaml -n monitoring \
     rollout status deployment/blackbox-exporter-prometheus-blackbox-exporter \
     --timeout=120s
   ```

5. Confirm Prometheus records
   `probe_success{job="blackbox-http",instance="https://monitoring.iotropolis.fi"}`
   as `1`, and check the same query with `instance="https://z2m.iotropolis.fi"`.
   A ready pod alone does not prove the public probes succeed.
6. Revoke the old certificate in Cloudflare's **Client Certificates** page.
   Remove its fingerprint from any explicit allow rules. Verify the old
   certificate is denied, the new probe still succeeds, and requests without
   a certificate remain blocked.

Rotation or revocation of this shared certificate affects both monitoring and
Z2M probes. Updating the Secret does not require a Terraform apply. Never disable
mTLS or server TLS verification to fix a probe.

#### Emergency revocation and recovery

If the private key is exposed, revoke the affected certificate in Cloudflare
immediately rather than waiting for a replacement. Remove any explicit allow
rule for that certificate and verify it no longer grants access. Deleting the
Kubernetes Secret or local files alone does not revoke a certificate.

The public probe will fail until a replacement is authorized, uploaded to the
Secret, and loaded by the exporter using the rotation steps above. This outage
is expected; do not bypass the mTLS requirement to suppress the alert. Revoking
a certificate shared with another client also removes that client's access.

For cluster recovery, recreate the `monitoring` namespace through the normal
provisioning workflow, restore the Secret from securely backed-up PEM files
before the exporter rollout, and verify probe success. If those files are
unavailable, issue a new client certificate and revoke the lost one. Terraform
cannot recover the credential because it stores only the Secret's name.

Deployed and verified on 2026-10-28: the reviewed plan updated only the
Prometheus and Blackbox Exporter releases in place. The exporter returned HTTP
200 and `probe_success 1` for the public monitoring URL, and Prometheus recorded
the successful result using `http_2xx_mtls`. Other targets retained `http_2xx`
and all four endpoint probes succeeded. Requests without a client certificate
still returned HTTP 403. A post-apply full Terraform plan reported no changes.

Z2M's probe was subsequently switched to `http_2xx_mtls` on 2026-10-28 using the
same Secret. Only the Prometheus release needed an in-place update. The exporter
returned HTTP 200 and `probe_success 1`, and Prometheus recorded a successful
Z2M scrape with `module=http_2xx_mtls`. The post-apply plan reported no changes.
Cloudflare enforcement was subsequently enabled and verified on 2026-10-28:
both Z2M and monitoring returned HTTP 403 without a client certificate, while
fresh exporter probes using the shared certificate returned HTTP 200 and
`probe_success 1` for both endpoints. The separate Finland-only WAF restriction
has not been verified from a non-Finnish connection.

## Home Assistant — manual settings

Home Assistant no longer reads HTTP settings from `configuration.yaml`; they live in its own storage on the PVC and are not managed by Terraform. After a fresh install or PVC loss, set them again in the UI under **Settings** > **System** > **Network**:

- Reverse proxy: `use_x_forwarded_for` enabled
- Trusted proxies: the Traefik pod network (microk8s default `10.1.0.0/16`)

Without these, requests via `https://hass.<root_domain>` fail with `400 Bad Request`.

## Nextcloud — PHP security updates

The Nextcloud application image is pinned independently of the Helm chart in
[`modules/nextcloud/helm.tf`](modules/nextcloud/helm.tf). The chart's `appVersion`
does not identify the PHP version running in the container.

The configured image is `nextcloud:35.0.2-apache`, pinned to multi-platform digest
`sha256:6b015097ca6c30f97d172365f886c27f865e16f8e6ac2d1e80bc1433bc2580da`.
The running MicroK8s Linux ARM64 container was verified on 2026-11-05 to contain
PHP **8.5.12** and Nextcloud **35.0.2**. The earlier 33.0.10 update supplied
PHP 8.4.27, which fixes
[CVE-2026-109618 and CVE-2026-109619](https://www.php.net/archive/2026.php#2026-10-21-5),
which affect web-facing PHP, including Apache mod_php. Runtime verification
applies to ARM64, the architecture selected by this deployment.

For subsequent image updates:

1. Verify that a recoverable Nextcloud data and PostgreSQL backup is available.
   Image updates can also upgrade persisted application/database state;
   reverting the image alone is not a safe rollback. Follow the sequential major
   maintenance procedure above when changing major versions.
2. From this directory, run `terraform plan -var-file=env.tfvars` and review the
   changes. Apply only after approval, using the normal Terraform workflow above.
3. After rollout, verify readiness, the running image ID and PHP version against
   the **MicroK8s** cluster, not a local Rancher Desktop context:

   ```bash
   kubectl --kubeconfig ~/repos/omat/iotropolis/iotropolis.yaml -n nextcloud rollout status deployment/nextcloud --timeout=300s
   kubectl --kubeconfig ~/repos/omat/iotropolis/iotropolis.yaml -n nextcloud get pods -o 'custom-columns=NAME:.metadata.name,IMAGES:.spec.containers[*].image,IMAGE_IDS:.status.containerStatuses[*].imageID'
   kubectl --kubeconfig ~/repos/omat/iotropolis/iotropolis.yaml -n nextcloud exec deployment/nextcloud -c nextcloud -- php -v
   ```

   Runtimes may report a platform digest rather than the multi-platform digest;
   verify that it belongs to the pinned image.
   Also check Nextcloud login and file upload/download after the upgrade.

For future updates, select an official Apache image within the supported
Nextcloud upgrade path, verify its ARM64 PHP runtime, and update both the tag and
digest. Helm chart updates and pod restarts alone do not guarantee a PHP fix;
`IfNotPresent` is safe here because the image content is pinned by digest.
Repository changes alone do not remediate the running cluster.

The application uses a dedicated `nextcloud-app` service account without API
permissions and with automatic service-account token mounting disabled. The
chart's `rbac.enabled` selects this Terraform-managed account; it does not grant
the application Kubernetes API access. The legacy `nextcloud-backup` account
and namespace-scoped permissions are retired. Cluster authorization
must also enforce RBAC, configured by the MicroK8s Ansible addon list; removing a
token alone does not fix a cluster using `AlwaysAllow`.

## Application maintenance acceptance (2026-11-05)

The completed maintenance upgraded Prometheus to chart **29.40.3**, blackbox
exporter to **11.20.2**, Grafana to **14.3.1** (application **13.3.0**) and Loki to
**21.0.0** (application **3.7.9**). The unused Uptime Kuma module now specifies
chart **4.2.0**; it remains uninstantiated and no new service was deployed.

Nextcloud was upgraded **33.0.10 -> 34.0.5 -> 35.0.2**, with a fresh retained
application-consistent backup before each major transition. Three cron cycles
and the preview migration completed on 34 before proceeding. Final acceptance
verified maintenance off, no pending database upgrade, the login endpoint and
authenticated WebDAV write/read/delete. The temporary acceptance token was
revoked and the test file removed. The owner subsequently confirmed successful
interactive administrator login on 2026-11-05. The stored Kubernetes password
returned 401 during the intermediate automated check; no account password was
reset and synchronization of that secret was not verified.

All ten PVC identities were preserved, all active cluster pods were Ready, and
all six external probes passed. Grafana retained its four dashboards, two
datasources, fifteen alert rules and Telegram contact point; Loki still returned
recent logs. PostgreSQL remains on **17**; version 18 requires a separate data
migration and is deliberately deferred. Pre-33 and pre-34 rollback snapshots
remain outside normal production retention; they are not new full restore-test
acceptances. The previously accepted recovery point remains intact.

## Monitoring and backup image updates (2026-10-22)

At that maintenance, the Prometheus chart was pinned to **29.37.1** (Prometheus **3.15.1**,
Alertmanager **0.34.1**, kube-state-metrics **2.20.0**, node-exporter **1.12.1**).
The upgrade preserved the existing monitoring PVCs. After upgrades, verify all
scrape targets and evaluate the PromQL expressions provisioned by the Grafana
module; successful scraping alone does not prove endpoint probes succeed.
At that update, Z2M's public probe failed after its Cloudflare Tunnel route was
removed. Public probing was subsequently restored; its mTLS probe configuration
and Cloudflare enforcement status are documented above.

The former Alpine backup image and its build/scan workflows were retired after
Restic production recovery acceptance on 2026-11-05. Its kubectl dependency is no
longer part of the backup mechanism.

## Backup recovery acceptance and legacy retirement (2026-11-05)

The node was upgraded from MicroK8s **1.35.6** to **1.36.2**, tracking
**1.36/stable**, on 2026-11-05 using the
[explicit Ansible maintenance playbook](../../../os/ansible/upgrade-microk8s.yml).
A fresh native datastore archive and args/certificates/credentials were encrypted
in S3 and byte-verified before the refresh. Post-upgrade node, pods and controllers
were ready and all PV/PVC identities and specifications were unchanged.
This changes Kubernetes, not application chart/image versions. Minor upgrades
are explicitly approved operations; they are not scheduled or performed by
Terraform deployment.

The legacy tar/SQL mechanism is replaced by the
[application-consistent Restic service](../../../ops/backups/README.md).
Full S3 recovery passed on 2026-11-04 at 23:44 Europe/Helsinki: 48,090 files,
two SQLite checks, and 127 PostgreSQL public tables imported in isolation.
This does not prove application startup or full node rebuild.

Retirement removes exactly four CronJobs, four script ConfigMaps, three AWS
Secrets and Nextcloud's dedicated backup ServiceAccount/Role/RoleBinding.
Application Helm releases, PVCs and databases must not change in the plan.
The old scripts, image, build workflow and image-only scan/Renovate configuration
are removed too. Remove `s3_backup_bucket_base_path`, `s3_backup_bucket_access_key`,
`s3_backup_bucket_secret_key` and `backup_image_tag` from private `env.tfvars`
copies. Old S3 recovery objects are left to their existing 30-day expiration.
Revoke the old AWS key only after confirming its identity is backup-only;
never revoke the Terraform backend or new Restic credentials.

Older states still using unversioned backup secrets need separate retirement
review; do not import those obsolete secrets using the volume migration example.

The agreed target is **client-side encrypted Restic backups to AWS S3 Standard**
with **7 daily, 4 weekly and 3 monthly** recovery points. Unchanged file chunks
are shared between snapshots; those counts are not full independent copies.
The repository password must be stored outside the Pi as well as in the
encrypted Ansible vault. Losing it makes the backups unrecoverable.
The [separate storage foundation](../../backups/terraform/README.md) is now
provisioned and tested with synthetic data. The user confirmed off-node password
storage and approved [application-consistent production backup and isolated
recovery testing](../../../ops/backups/README.md). Daily 00:30 Europe/Helsinki
backups and 7/4/3 retention are enabled after that acceptance check.

Bucket settings were verified read-only using the local `iotropolis` AWS
profile: **eu-north-1**, all four public-access blocks enabled, default SSE-S3
encryption, versioning not enabled, and an enabled **30-day expiration rule
covering every object**. The Kubernetes backup identity cannot inspect these
settings. Do not initialize Restic in this bucket: its lifecycle would delete
chunks still referenced by retained snapshots. Prefer a separate private
backup bucket with no age-based expiration or offline archive transitions;
leave the legacy bucket policy unchanged. The new dedicated bucket has been
created with these protections; its only lifecycle rule aborts incomplete
multipart uploads after seven days.

Restic needs old chunks available for normal maintenance as well as recovery.
S3 Standard is selected to avoid retrieval
charges and minimum-storage-duration penalties during pruning; do not
silently replace it with Glacier or Intelligent-Tiering's optional archive
tiers. Bucket versioning can retain deleted chunks and add costs; assess its
noncurrent-version retention separately without weakening unrelated data.

### Cost envelope

The [AWS S3 Stockholm price list](https://pricing.us-east-1.amazonaws.com/offers/v1.0/aws/AmazonS3/current/eu-north-1/index.json),
checked 2026-11-04, lists Standard at USD **0.023/GB-month**, PUT/LIST at
**0.005/1,000 requests**, and GET at **0.0004/1,000 requests**.

| Stored unique data, including retained changes | Standard storage/month |
|---|---:|
| 50 GB | USD 1.15 |
| 100 GB | USD 2.30 |

These are storage-only estimates, not a budget cap or EUR prices: extra
applications, retained changed/deleted chunks, repository overhead, requests,
taxes and applicable internet egress add to the total. Upload bandwidth into
S3 is not charged by S3. Already-compressed photos generally do not shrink
much. Confirm the actual bucket region and measure the first encrypted backup
and subsequent changes before forecasting the steady-state bill. A full
recovery may incur internet transfer charges; AWS free transfer allowances
are shared with the account's other usage, not reserved for these backups.

Required order: legacy failure-handling fix; bucket/key preparation; encrypted
incremental backups with bounded retention; isolated file and database restore
tests; cluster datastore backup; only then a separately approved MicroK8s
upgrade. A datastore backup does not include hostpath PVC contents.

Run the credential-free failure-path tests with:

```bash
python3 -m unittest discover -s iac/k8s/terraform/jobs -p 'test_*.py'
```

## Grafana and Home Assistant updates (2026-10-22)

Grafana chart **12.11.2** deploys Grafana **13.2.0**; Home Assistant chart
**0.3.87** deploys Home Assistant **2026.10.2**. Both application versions come
from their charts, so even a chart-only PR can upgrade the application and its
persisted database.

Before these upgrades, each application was stopped briefly and its complete
data volume archived on the Pi. Root-only backups are retained at
`/var/backups/iotropolis/20261022-grafana-ha/`:

- `grafana-before-13.2.tar.gz`
- `hass-before-2026.10.tar.gz`

These archives contain secrets; do not commit or publish them. Their archive
structure was checked, but a complete restore has not been tested. They reside
on the same disk as the workloads and are rollback copies, not off-node disaster
recovery backups. Database migrations may require restoring the corresponding
data archive as well as reverting the chart.

Post-upgrade checks verified Grafana's database health, four dashboards,
fourteen alert rules, one contact point, both datasource health checks and
error-free rule evaluation. Telegram delivery was not exercised.
Home Assistant's built-in configuration check passed with the new runtime.
The registry retained 63 MQTT entities, one automation and thirteen integration
entries; an established MQTT connection was observed. Registry counts and HTTP
readiness do not prove physical device behavior: test a normal device action
and the important automations manually after updating.

## Modules

Traefik implements the Kubernetes Gateway API. A shared Gateway terminates TLS
using a cert-manager wildcard certificate; the application modules expose their
services through HTTPRoutes. Public access is subject to Cloudflare policies.
Renovate tracks the independently pinned Traefik chart and image. Review their
compatibility and Gateway API support before updating either one. Gateway API
releases appear on the Renovate Dependency Dashboard only: requesting an update
changes the bundle filename reference, not the vendored CRDs. Manually review,
vendor and plan CRD upgrades; never merge a filename-only update. Confirm which
CRDs Terraform manages before applying: the current `kubectl_manifest` resource
tracks only the GatewayClass CRD from the multi-document bundle, not the other
CRDs. A full upgrade requires a separately reviewed ownership and rollout plan.
Verify listeners, routes, TLS and application reachability after changes.

| Module | Namespace | Description |
|---|---|---|
| `cert-manager` | `cert-manager` | TLS certificates via Let's Encrypt (DNS-01 via Cloudflare) |
| `traefik` | `traefik` | Gateway API controller and shared TLS Gateway |
| `load-balancer` | `metallb` | MetalLB bare-metal load balancer |
| `prometheus` | `monitoring` | Prometheus + Alertmanager + node-exporter + kube-state-metrics |
| `blackbox-exporter` | `monitoring` | HTTP/HTTPS endpoint probing |
| `grafana` | `grafana` | Dashboards, alert rules, Telegram notifications (150Mi memory request, 512Mi limit) |
| `loki` | `logging` | Log aggregation (SingleBinary mode, local filesystem) |
| `mqtt` | `mqtt` | Mosquitto MQTT broker |
| `zigbee2mqtt` | `z2m` | Zigbee coordinator bridge |
| `homeassistant` | `hass` | Home Assistant |
| `nextcloud` | `nextcloud` | Nextcloud + PostgreSQL + Redis |
| `uptime-kuma` | `uptime-kuma` | Uptime monitoring |
