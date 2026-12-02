# iotropolis — projektin yleiskuvaus

Yksittäisen Raspberry Pi 5 -laitteen koko elinkaaren kattava monorepo. Hallinnoi
fyysisen noden käyttöjärjestelmäkonfiguraation (Ansible), Kubernetes-työkuormat
(Terraform + Helm) sekä varmuuskopioinnin AWS S3:een (Restic).

## Tarkoitus

Henkilökohtainen älykotiympäristö, joka pyörittää kodinhallinnan, tiedostojenhallinnan
ja monitoroinnin samalla solmulla. Ulkoinen pääsy kulkee Cloudflare Tunnelin kautta —
ei auki olevia inbound-portteja.

## Laitteisto

- **Node**: Raspberry Pi 5, Argon One V3 -kotelo
- **Tallennus**: 465 GB NVMe (käynnistys + klusterin tallennus)
- **Zigbee-koordinaattori**: Sonoff Zigbee 3.0 USB Dongle Plus V2
- **Kubernetes**: MicroK8s `1.36/stable`, single-node

## Hakemistorakenne

```
iotropolis/
  iac/
    backups/terraform/     # AWS S3 Restic-bucket + IAM — manuaalisesti ajettava
    k8s/terraform/         # Kubernetes-työkuormat Terraformilla + Helmillä
  ops/
    backups/               # Python-skriptit: backup.py, freshness.py, restore_check.py
    node-observer/         # Pi:llä ajettava viikottainen Copilot CLI -tarkastus
  os/
    ansible/               # Noden provisiointi: roolit, inventory, group_vars, vault
  .github/
    workflows/             # CI/CD: validointi (ubuntu-latest), apply (self-hosted Pi)
    agents/                # Copilot-agenttiprofiilit Ansible- ja Terraform-katselmuksiin
    renovate.json          # Riippuvuuspäivitykset
```

Logiikka: `iac/` on deklaratiivinen infratila, `ops/` on operatiivinen automaatio,
`os/` on noden elinkaaren hallinta. Nämä pidetään erillään — Terraform apply ei
koskaan koske Ansible-konfiguraatioon eikä backup-Terraform-rootiin.

## Kubernetes-sovellukset

| Sovellus | Namespace | Kuvaus |
|---|---|---|
| cert-manager | cert-manager | Let's Encrypt -sertifikaatit Cloudflare DNS-01 |
| MetalLB | metallb | L2-tila, varattu IP `192.168.1.251` |
| ingress-nginx | ingress-nginx | NGINX-sisääntulo |
| Mosquitto | mqtt | MQTT-välittäjä |
| Zigbee2MQTT | hass | Zigbee-koordinaattori |
| Home Assistant | hass | Kotiautomaatiokeskus |
| Nextcloud | nextcloud | Tiedostopalvelin + PostgreSQL 17 + Redis |
| Prometheus | monitoring | Metriikat + hälytykset |
| Blackbox Exporter | monitoring | HTTP-probit, mTLS-tuki |
| Loki | monitoring | Lokiaggregointi |
| Grafana | monitoring | Visualisointi + Telegram-hälytykset |
| Uptime Kuma | monitoring | Käytettävyysmonitorointi |

## Avoimet TODO-asiat (tarkistettu 2026-11-05)

- [ ] Koko nodebuildin palautustesti (vaatii varalaitteet)
- [ ] Ubuntu 24.04 → 26 LTS -päivitys (erillinen huoltoikkuna)
- [ ] PostgreSQL 17 → 18 -migraatio (Renovate PR #39 auki tarkoituksella)
- [ ] Palautushyväksynnän uusiminen viimeisimpien päivitysten jälkeen
