# Encrypted backup storage

This is a **separate, manually applied Terraform root**. The Kubernetes apply
workflow never applies this directory. State uses the existing private state
bucket with its own `backups/terraform.tfstate` key and S3 locking.

The stack provisions a Stockholm S3 bucket, a TLS-only bucket policy, blocked
public access, disabled ACLs, SSE-S3 encryption, and one IAM user's access key.
That user can list the bucket, read/write/delete objects under `repository/`,
and overwrite one minimal `monitoring/backup-success` heartbeat (no payload data).
The AWS `iotropolis` profile provisions infrastructure; it is
not installed as the backup identity.

An existing GitHub OIDC provider (`token.actions.githubusercontent.com`, audience
`sts.amazonaws.com`) is required. This stack adds a main-branch-only role for the
[independent freshness check](../../../ops/backups/README.md#independent-freshness-alert)
with `s3:GetObject` on the single heartbeat only. It cannot access the encrypted
repository or update its timestamp. Outputs `freshness_role_arn` and `bucket_name`
populate GitHub variables `BACKUP_FRESHNESS_ROLE` and `BACKUP_FRESHNESS_BUCKET`.
Telegram repository secrets reuse the existing vault bot credentials; never
print them. No AWS secret is copied to GitHub.

There are **no object expiration or storage-class transition rules**. Only
incomplete multipart uploads expire after seven days. Restic performs
client-side encryption; SSE-S3 is an additional server-side layer.
The bucket has `prevent_destroy` and `force_destroy=false`. Versioning and
Object Lock are not enabled: this minimizes storage costs, but a compromised
backup writer can delete recovery data. Restic retention is not ransomware
protection or an immutable backup.

## Provisioning

```bash
cd iac/backups/terraform
terraform init -lockfile=readonly
terraform validate
terraform plan -out=review.tfplan
terraform apply review.tfplan
```

Plans and state contain the access key secret. Never publish them or print
`terraform output -json` in CI logs. Transfer outputs directly into the
encrypted Ansible vault without plaintext intermediate files:

| Terraform output | Vault variable |
|---|---|
| `repository` | `vault_restic_repository` |
| `access_key_id` | `vault_restic_aws_access_key_id` |
| `secret_access_key` | `vault_restic_aws_secret_access_key` |

Generate a separate random `vault_restic_password` and keep it in a password
manager outside the Pi. It is not the AWS access key. Recovery needs both AWS
access to the repository and this password; changing AWS keys does not require
changing the Restic password. Do not initialize a replacement repository on
connectivity/authentication failure.

The [Ansible role](../../../os/ansible/README.md#restic-foundation) installs
the tool and private credentials; no backup timer is enabled by this foundation.
Before data ingestion, verify the key has been saved off-node and use isolated
test data to exercise backup, retention, check and restore. Production backup
orchestration must coordinate application writes and database exports before
enabling a schedule. Legacy backup schedules are unchanged.

The target retention is 7 daily, 4 weekly and 3 monthly snapshots. See the
[cost envelope and migration status](../../k8s/terraform/README.md#backup-recovery-readiness-and-migration-2026-11-04).
Unchanged photo chunks are shared, not uploaded 14 times.

## Verified foundation (2026-11-04)

The stack is applied with no Terraform drift. The Pi's distribution Restic
0.16.4 initialized a version-2 repository using the dedicated backup identity.
Two synthetic backups verified that unchanged content adds no further data
bytes; `check --read-data` passed and an isolated restore matched the original
64 KiB fixture byte-for-byte. The 7/4/3 retention dry-run succeeded without
deleting anything. The synthetic snapshots remain tagged `bootstrap-check`.

No application data has been backed up to this repository yet. A successful
synthetic round-trip proves connectivity, encryption and basic recovery, not
Nextcloud/database consistency or a complete disaster-recovery procedure.
Production ingestion waits for off-node password storage and application-aware
backup orchestration.
