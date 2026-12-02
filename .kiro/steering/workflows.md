# iotropolis — työnkulut ja käyttöohjeet

## Kubernetes-muutokset (iac/k8s/terraform)

```
Branch → PR
  ↓
CI: terraform fmt + init -backend=false + validate (ubuntu-latest)
  ↓
Manuaalinen katselmus + merge → main
  ↓
terraform-apply.yml käynnistyy automaattisesti (self-hosted Pi)
  ├── Odottaa operation.lock (max 20min, koordinoi varmuuskopiointiin)
  ├── terraform init -lockfile=readonly
  ├── terraform fmt -check + validate
  └── terraform apply -auto-approve -parallelism=2
        → Lokit: ~/.local/state/iotropolis/deployments/<run-id>/
        → Telegram-ilmoitus onnistumisesta/epäonnistumisesta
```

**Huomio**: Direct push ei triggeroi deploymentia. Peräkkäiset applyjet jonottuvat.

## OS/Ansible-muutokset

```
Branch → PR
  ↓
CI: inventory parse + syntax-check + ansible-lint --profile min
  ↓
Manuaalinen merge → main
  ↓
MANUAALINEN ajo paikalliselta koneelta:
  cd os/ansible
  ansible-playbook -i inventory.yml playbook.yml --ask-vault-pass
```

**Ei automaattista Ansible-deploymentia koskaan.**

Yksittäinen rooli (esim. backup):
```bash
ansible-playbook playbook.yml --tags restic_backup --ask-vault-pass
```

Dry run ensin:
```bash
ansible-playbook -i inventory.yml playbook.yml --check --ask-vault-pass
```

## Backup-Terraform (iac/backups/terraform)

```
Branch → PR
  ↓
CI: fmt + init + validate + terraform test (ei AWS-credentialeita)
  ↓
Manuaalinen merge → main
  ↓
MANUAALINEN ajo kehittäjän koneelta:
  cd iac/backups/terraform
  terraform apply
```

**CI ei koskaan aja tätä rootia automaattisesti.**

## Riippuvuuspäivitykset (Renovate)

Renovate avaa PRt automaattisesti **maanantai–torstai klo 05–07 Europe/Helsinki**.

| Päivitystyyppi | PR-ryhmä | Erityishuomio |
|---|---|---|
| Helm-chartit | yksi "helm charts" PR | merge → automaattinen terraform apply |
| Terraform-providerit | yksi "terraform providers" PR | merge → automaattinen terraform apply |
| GitHub Actions | yksi "github actions" PR | ei deploymentia |
| MicroK8s | erillinen PR, ei aikaikkunaa | **EI koskaan automaattista päivitystä** |
| Zigbee2MQTT image | erillinen PR | merge → automaattinen terraform apply |
| Nextcloud image + digest | erillinen PR | merge → automaattinen terraform apply |
| cloudflared image | erillinen PR | merge → manuaalinen Ansible-ajo |

## MicroK8s-minor-versiopäivitys

```bash
# Ensin dry run
ansible-playbook upgrade-microk8s.yml --check -e microk8s_upgrade_confirm=true

# Sitten itse ajo (vaatii eksplisiittisen confirm joka kerta)
ansible-playbook upgrade-microk8s.yml -e microk8s_upgrade_confirm=true
```

**Ei koskaan skipattu minor-versio.** Renovate-PR muuttaa `microk8s_channel`-muuttujan,
mutta playbook on ajettava käsin erillisessä huoltoikkunassa.

## Varmuuskopio-operaatiot

Manuaalinen ajo:
```bash
ssh rpi5 'sudo systemctl start --no-block iotropolis-backup.service'
ssh rpi5 'sudo systemctl status iotropolis-backup.service --no-pager'
```

Palautustesti (manuaalinen hyväksyntätesti):
```bash
ssh rpi5 'sudo systemctl start --no-block iotropolis-backup-restore-check.service'
```

Tarkista viimeisin onnistunut varmuuskopio:
```bash
ssh rpi5 'sudo cat /var/lib/iotropolis-backup/last-success.json'
```

## Locking-logiikka

`/var/lib/iotropolis-maintenance/operation.lock` — eksklusiivinen flock, jota pitävät:
- `terraform apply` (CI-ajo)
- backup staging-vaihe (ei upload-vaihe)
- MicroK8s-päivitystyökalu

Tämä estää samanaikaisen deploymenin ja varmuuskopioinnin.

## Versioiden päivitysprosessi (Helm/image)

1. Renovate avaa PR (tai avaa itse manuaalisesti)
2. Tarkista release notes — erityisesti Nextcloud-major-versioissa upgrade path
3. Varmista ARM64-tuki (Nextcloud image: `nextcloud:<versio>-apache`)
4. Merge → terraform apply käynnistyy automaattisesti
5. Seuraa Telegram-ilmoitusta

**Nextcloud-major-versio**: noudata tuettua upgrade pathia (ei yli yhden major-version hyppyjä).
Muuta image-tagi **ja** digest samalla kertaa.

## Terraform-tilan hallinta

- S3-backend: `iotropolis-terraform-state`, alue `eu-north-1`, profiili `iotropolis`
- k8s-avain: `k8s/terraform.tfstate`
- backups-avain: `backups/terraform.tfstate`
- Natiivi S3-lukitus (`use_lockfile = true`)

Manuaalinen init paikallisesti (klusterimuutosten testaamiseen):
```bash
cd iac/k8s/terraform
terraform init -var-file="$HOME/.config/iotropolis/env.tfvars"
terraform plan -var-file="$HOME/.config/iotropolis/env.tfvars"
```
