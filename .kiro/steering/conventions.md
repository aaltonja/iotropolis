# iotropolis — koodikonventiot ja nimeämiskäytännöt

## Terraform

### Nimeäminen
- **Moduulit**: `kebab-case` (`cert-manager`, `load-balancer`, `ingress`)
- **Muuttujat**: `snake_case` (`kubeconfig_path`, `cert_manager_namespace`)
- **Sensitive-arvot**: kaikille salaisuuksille `sensitive = true`
- **Helm-releaset**: yksittäinen sana tai kebab (`cert-manager`, `mosquitto`, `metallb`, `ingress-nginx-controller`)
- **Namespacet**: yksittäinen sana tai sovelluksen lyhennys (`mqtt`, `hass`, `nextcloud`, `monitoring`)

### Tiedostorakenne moduulissa
```
modules/<nimi>/
  helm.tf        # Helm release + values
  secrets.tf     # Kubernetes Secrets
  variables.tf   # Muuttujat
  namespace.tf   # Namespace (tarvittaessa)
  ingress.tf     # Ingress-resurssit (tarvittaessa)
  pvc.tf         # PersistentVolumeClaim (tarvittaessa)
```

Juuri-tason tiedostot:
- `main.tf` — moduulikutsut
- `variables.tf` — kaikki input-muuttujat
- `terraform.tf` — required_providers ja versiot
- `backend.tf` — S3-backend
- `users.tf` — Mosquitto-käyttäjät (nykyisin `locals`-blokki)
- `namespace.tf` — monitoring-namespace

### Versiointi
- Terraform-versio: `~> 1.10` k8s-rootissa, `>= 1.10.0` backups-rootissa
- CI ja Pi käyttävät `1.17.1` — pidä nämä samassa versiossa
- Provider-versiot lukittu `.terraform.lock.hcl`-tiedostoon, älä muokkaa käsin

### Image-pinnaus
- Zigbee2MQTT ja Nextcloud pinnattuna **tagilla + SHA-256-digestillä**
- Muut sovellukset Helm-chart-versiolla
- Renovate seuraa image-päivityksiä custom regex managereilla

## Ansible

### Nimeäminen
- **Roolit**: `snake_case` (`restic_backup`, `node_observer`, `github_runner`)
- **Muuttujat**: `snake_case` (`node_username`, `microk8s_channel`)
- **Vault-muuttujat**: etuliite `vault_` (`vault_restic_password`, `vault_cloudflared_tunnel_token`)

### Tiedostorakenne
```
os/ansible/
  group_vars/all/
    vars.yml     # Kaikki ei-sensitiiviset muuttujat
    vault.yml    # Ansible Vault -salattu (ei koskaan committata salaamattomana)
  roles/<nimi>/
    tasks/main.yml
    files/
    templates/
  inventory.yml
  playbook.yml
  requirements.yml   # Ansible collections
```

### Vault-käytäntö
- Vault-tiedosto aina salattuna ennen committausta
- Vault-salasana säilytetään salasananhallintajärjestelmässä (esim. 1Password)
- Ei koskaan committata sensitiivisiä arvoja vars.yml:ään

## GitHub Actions

### Workflow-käytännöt
- Validointi: `ubuntu-latest` (ei klusterin/staten credentialeita)
- Deploy: `self-hosted, linux, ARM64, iotropolis-deploy` (Pi)
- Concurrency `terraform-apply-main`, `cancel-in-progress: false` (jonotetaan, ei peruuteta)
- Terraform-lokit kirjoitetaan Pi:lle `~/.local/state/iotropolis/deployments/` — ei julkaista artifakteina
- `persist-credentials: false` kaikissa `actions/checkout`-vaiheissa

### Triggerit
- Terraform-validate: PR → `main` (kaikki PRt)
- Terraform-apply: PR suljettu (merged) → `main`, vain `iac/k8s/terraform/**`
- Ansible-validate: PR/push → `main`, muutokset `os/ansible/**`
- Backup-freshness: ajastettu joka 6h + manuaalinen dispatch

## Git

- `main` on ainoa suojattu haara
- Node-observer käyttää `node-observer/<run-id>` -branch-nimeämistä draft-PR:ille
- Direct push `main`-haaraan ei triggeroi Terraform-deploymentia — ainoastaan merged PR
- Ei `env.tfvars`- tai `vault.yml`-tiedostoja committata salaamattomina

## Turvallisuuskäytännöt

- `prevent_destroy = true` Restic-S3-bucketissa
- TLS-only-policy S3-bucketeissa
- GitHub OIDC (ei pitkäikäisiä access keyejä) backup-freshness-workflowssa
- IAM-oikeudet minimoitu: backup-freshness-rooli lukee ainoastaan yhden heartbeat-objektin
- Sensitiiviset arvot: `sensitive = true` kaikille salaisuuksille Terraformissa
- Trivy-scan joka PR:llä + viikoittain (maanantai 04:00 UTC)
