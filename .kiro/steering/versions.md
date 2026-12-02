# iotropolis — nykyiset versiot ja riippuvuudet

Viite ajantasaisiin versioihin. Päivitä kun versioita nostetaan.

## Infrastruktuuri

| Komponentti | Versio | Sijainti |
|---|---|---|
| Terraform (CI + Pi) | 1.17.1 | `terraform-apply.yml`, `terraform-validate.yml`, `vars.yml` |
| MicroK8s | 1.36/stable | `os/ansible/group_vars/all/vars.yml` |
| GitHub Actions runner | 2.338.2 | `os/ansible/group_vars/all/vars.yml` |

## Terraform-providerit (k8s)

| Provider | Versio | Constraint |
|---|---|---|
| hashicorp/kubernetes | 3.5.0 | `~> 3.5.0` |
| hashicorp/helm | 3.3.0 | `>= 2.17.0` |
| gavinbunney/kubectl | 1.19.0 | `1.19.0` |

## Terraform-providerit (backups)

| Provider | Versio | Constraint |
|---|---|---|
| hashicorp/aws | 6.72.0 | kiinteä |

## Helm-chartit

| Sovellus | Chart-nimi | Versio |
|---|---|---|
| cert-manager | jetstack/cert-manager | v1.21.3 |
| MetalLB | metallb/metallb | 0.16.2 |
| ingress-nginx | kubernetes/ingress-nginx | 4.15.1 |
| Zigbee2MQTT | koenkk/zigbee2mqtt-chart | 2.14.3 |
| Home Assistant | pajikos/home-assistant | 0.3.91 |
| Nextcloud | nextcloud/nextcloud | 9.4.1 |
| Prometheus | prometheus-community/prometheus | 29.47.2 |
| Blackbox Exporter | prometheus-community/prometheus-blackbox-exporter | 11.21.3 |
| Loki | grafana-community/loki | 21.2.1 |
| Grafana | grafana-community/grafana | 14.4.1 |
| Uptime Kuma | irsigler/uptime-kuma | 4.2.0 |

## Sovelluskuvat (pinnattu)

| Sovellus | Image | Sijainti |
|---|---|---|
| Nextcloud | `nextcloud:35.0.2-apache@sha256:786c10…` | `iac/k8s/terraform/modules/nextcloud/helm.tf` |
| cloudflared | `cloudflare/cloudflared:2026.11.0` | `os/ansible/group_vars/all/vars.yml` |
| Zigbee2MQTT | tag + digest (Renovate seuraa) | `iac/k8s/terraform/modules/zigbee2mqtt/helm.tf` |

## Node-observer

| Komponentti | Versio |
|---|---|
| Copilot CLI (ARM64) | v1.0.92 |

## Avoimet versiopäivitykset (tarkoituksella pidätetty)

| Päivitys | Syy | Viite |
|---|---|---|
| PostgreSQL 17 → 18 | Vaatii migraatioprosessin + Nextcloud-yhteensopivuustestin | Renovate PR #39 |
| Ubuntu 24.04 → 26 LTS | Vaatii ARM64-yhteensopivuustarkistuksen (MicroK8s, Docker, Argon, runner) | README.md TODO |
