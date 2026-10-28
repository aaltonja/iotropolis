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
  to = module.homeassistant.kubernetes_secret_v1.hass_backup_secrets
  id = "hass/hass-backup-secrets"
}
import {
  to = module.zigbee2mqtt.kubernetes_secret_v1.z2m_backup_secrets
  id = "z2m/z2m-backup-secrets"
}
import {
  to = module.nextcloud.kubernetes_secret_v1.nextcloud_backup_secrets
  id = "nextcloud/nextcloud-backup-secrets"
}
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
| `lb_reserved_ip` | MetalLB IP for the ingress load balancer |
| `root_domain` | Base domain (e.g. `iotropolis.fi`) |
| `cloudflare_dns_api_token` | Cloudflare API token for cert-manager DNS-01 challenge |
| `acme_email` | Email for Let's Encrypt registration |
| `grafana_admin_password` | Grafana `admin` user password |
| `telegram_bot_token` | Telegram bot token for alert notifications (see below) |
| `telegram_chat_id` | Telegram chat ID to send alerts to (see below) |
| `s3_backup_bucket_access_key` | AWS access key for S3 backups |
| `s3_backup_bucket_secret_key` | AWS secret key for S3 backups |
| `s3_backup_bucket_base_path` | S3 path prefix for backups |
| `backup_image_tag` | Docker image tag for the backup cron job |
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
- Trusted proxies: the ingress-nginx pod network (microk8s default `10.1.0.0/16`)

Without these, requests via `https://hass.<root_domain>` fail with `400 Bad Request`.

## Nextcloud — PHP security updates

The Nextcloud application image is pinned independently of the Helm chart in
[`modules/nextcloud/helm.tf`](modules/nextcloud/helm.tf). The chart's `appVersion`
does not identify the PHP version running in the container.

The configured image is `nextcloud:33.0.10-apache`, pinned to multi-platform digest
`sha256:a4f8627d317e6de663b700f6a0d022530f038980930a4b81e967e7c19501b839`.
Its Linux ARM64 image was run locally and verified to contain PHP **8.4.27** and
Nextcloud **33.0.10**. PHP 8.4.27 fixes
[CVE-2026-109618 and CVE-2026-109619](https://www.php.net/archive/2026.php#2026-10-21-5),
which affect web-facing PHP, including Apache mod_php. This verification applies
to ARM64, the architecture selected by this deployment.

Before deploying this update:

1. Verify that a recoverable Nextcloud data and PostgreSQL backup is available.
   The update from 33.0.0 to 33.0.10 can also upgrade persisted application/database
   state; reverting the image alone is not a safe rollback.
2. From this directory, run `terraform plan -var-file=env.tfvars` and review the
   changes. Apply only after approval, using the normal Terraform workflow above.
3. After rollout, verify readiness, the running image ID and PHP version against
   the **MicroK8s** cluster, not a local Rancher Desktop context:

   ```bash
   kubectl --kubeconfig ~/repos/omat/iotropolis/iotropolis.yaml -n nextcloud rollout status deployment/nextcloud --timeout=300s
   kubectl --kubeconfig ~/repos/omat/iotropolis/iotropolis.yaml -n nextcloud get pods -o 'custom-columns=NAME:.metadata.name,IMAGES:.spec.containers[*].image,IMAGE_IDS:.status.containerStatuses[*].imageID'
   kubectl --kubeconfig ~/repos/omat/iotropolis/iotropolis.yaml -n nextcloud exec deployment/nextcloud -c nextcloud -- php -v
   ```

   The verified ARM64 manifest digest is
   `sha256:15531d894b5267cba3d0e001c3329c70b4e31ca5f4f0ae14c0a8c0cb57b1956d`;
   runtimes may report this platform digest rather than the multi-platform digest.
   Also check Nextcloud login and file upload/download after the upgrade.

For future updates, select an official Apache image within the supported
Nextcloud upgrade path, verify its ARM64 PHP runtime, and update both the tag and
digest. Helm chart updates and pod restarts alone do not guarantee a PHP fix;
`IfNotPresent` is safe here because the image content is pinned by digest.
Repository changes alone do not remediate the running cluster.

The application uses a dedicated `nextcloud-app` service account without API
permissions and with automatic service-account token mounting disabled. The
chart's `rbac.enabled` selects this Terraform-managed account; it does not grant
the application Kubernetes API access. Backup jobs keep their separate
`nextcloud-backup` account and namespace-scoped permissions. Cluster authorization
must also enforce RBAC, configured by the MicroK8s Ansible addon list; removing a
token alone does not fix a cluster using `AlwaysAllow`.

## Monitoring and backup image updates (2026-10-22)

The Prometheus chart is pinned to **29.37.1** (Prometheus **3.15.1**,
Alertmanager **0.34.1**, kube-state-metrics **2.20.0**, node-exporter **1.12.1**).
The upgrade preserved the existing monitoring PVCs. After upgrades, verify all
scrape targets and evaluate the PromQL expressions provisioned by the Grafana
module; successful scraping alone does not prove endpoint probes succeed.
At that update, Z2M's public probe failed after its Cloudflare Tunnel route was
removed. Public probing was subsequently restored; its mTLS probe configuration
and Cloudflare enforcement status are documented above.

The backup image now uses Alpine **3.24**. Set the gitignored `backup_image_tag`
to the published ARM64 build tag (`sha-ce76ece` for this update) and review a
Terraform plan before applying it. Changing the Dockerfile alone does not update
CronJobs. The image retains kubectl **1.36.1**, compatible with the **1.35** API
server; do not upgrade kubectl beyond the supported one-minor version skew.
The image's PostgreSQL client is **18.6**; this does not upgrade the PostgreSQL
server. A one-off test verified API access, database export/archive parsing and
S3 listing, not a full database restore or an S3 upload. Existing suspended
backup schedules remain suspended.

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

| Module | Namespace | Description |
|---|---|---|
| `cert-manager` | `cert-manager` | TLS certificates via Let's Encrypt (DNS-01 via Cloudflare) |
| `ingress` | `ingress-nginx` | NGINX ingress controller |
| `load-balancer` | `metallb` | MetalLB bare-metal load balancer |
| `prometheus` | `monitoring` | Prometheus + Alertmanager + node-exporter + kube-state-metrics |
| `blackbox-exporter` | `monitoring` | HTTP/HTTPS endpoint probing |
| `grafana` | `grafana` | Dashboards, alert rules, Telegram notifications (150Mi memory request, 512Mi limit) |
| `loki` | `logging` | Log aggregation (SingleBinary mode, local filesystem) |
| `mqtt` | `mqtt` | Mosquitto MQTT broker |
| `zigbee2mqtt` | `z2m` | Zigbee coordinator bridge |
| `homeassistant` | `hass` | Home Assistant |
| `nextcloud` | `nextcloud` | Nextcloud + PostgreSQL + Redis |
| `uptime-kuma` | `uptime-kuma` | Uptime monitoring _(module exists but not yet wired into main.tf)_ |
