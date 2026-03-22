---
applyTo: "**"
---

# iotropolis — Copilot instructions

## Documentation rules

Always keep documentation in sync with code changes. These rules apply to every change made in this repo:

- **New Ansible role** → add a row to the roles table in [os/ansible/README.md](os/ansible/README.md). If the role introduces a new variable, add it to the configuration table too.
- **New Terraform module** → add a row or section to [iac/k8s/terraform/README.md](iac/k8s/terraform/README.md). If it requires a new `env.tfvars` variable, add it to the variables table.
- **New `group_vars` variable** → document it in the configuration table in [os/ansible/README.md](os/ansible/README.md).
- **New hardware or node** → update the hardware section in [README.md](README.md) and add the host to `os/ansible/inventory.yml`.
- **New top-level directory or tool** → update the repository structure and stack overview in [README.md](README.md).
- **Secrets** → never commit plaintext secrets. Ansible secrets go in `group_vars/all/vault.yml` (ansible-vault encrypted). Terraform secrets go in `env.tfvars` (gitignored).

## Code conventions

### Ansible
- All roles must be idempotent — safe to re-run on a live node.
- Use `become: true` at the play level, `become: false` for tasks that must run as the node user.
- Sensitive values always come from `vault_*` prefixed variables defined in an ansible-vault file.
- Use `community.general` and `community.docker` collections — do not shell out when a dedicated module exists.
- New roles go in `os/ansible/roles/<role_name>/tasks/main.yml`.

### Terraform
- All modules live under `iac/k8s/terraform/modules/<name>/`.
- Pass secrets via `env.tfvars` variables — never hardcode them in `.tf` files.
- Follow existing module structure: `helm.tf`, `namespace.tf`, `variables.tf`.

## Repo layout

```
iotropolis/
  os/
    install.sh          # Legacy manual reference — do not add new steps here
    ansible/            # Ansible node provisioning
  iac/
    k8s/
      terraform/        # Kubernetes workloads
```
