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
| `Slow Endpoint Response` | Response time > 3s for 5m |
| `SSL Certificate Expiring Soon` | TLS cert expires within 14 days |
| `Pod Error Logs` | > 5 error/exception lines in 5m |
| `Pod Fatal/Panic Logs` | Any fatal/panic log line |

## Home Assistant — manual settings

Home Assistant no longer reads HTTP settings from `configuration.yaml`; they live in its own storage on the PVC and are not managed by Terraform. After a fresh install or PVC loss, set them again in the UI under **Settings** > **System** > **Network**:

- Reverse proxy: `use_x_forwarded_for` enabled
- Trusted proxies: the ingress-nginx pod network (microk8s default `10.1.0.0/16`)

Without these, requests via `https://hass.<root_domain>` fail with `400 Bad Request`.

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
