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

## Provider update checklist

Renovate updates the AWS version constraint and this root's
`.terraform.lock.hcl` together. This does **not** update Kubernetes providers,
Terraform itself, the AWS CLI or credentials. Merging this directory never
triggers the Kubernetes apply workflow: complete the manual checks below.

1. Read the provider release notes between the installed and proposed versions.
   For a major version, also follow the upstream upgrade guide. Look especially
   for S3/IAM schema changes, defaults, removals and state migrations.
2. Check out the PR and incorporate current `main`. Verify the diff only
   changes the intended provider/lockfile and related documentation.
3. Use the existing `iotropolis` AWS profile. Verify the account privately with
   `aws --profile iotropolis sts get-caller-identity`. State is sensitive because
   it includes the backup access key; retain a restricted, off-repository state
   recovery copy before any apply. Never upload state/plans as Actions artifacts
   or PR attachments. A state copy alone is not an infrastructure rollback.
4. Initialize and verify the lockfile. Do not delete it or hand-edit hashes.
   If regeneration is needed, use `terraform init -upgrade` only after pinning
   the intended version; review all changed provider selections afterwards.

   ```bash
   cd iac/backups/terraform
   terraform init -input=false -lockfile=readonly
   terraform providers lock \
     -platform=darwin_arm64 -platform=linux_arm64 -platform=linux_amd64
   terraform fmt -check
   terraform validate
   terraform test
   ```

   The platforms cover the developer Mac, Pi and hosted validation runners.
   Commit any legitimate generated lockfile additions, rerun CI, and require
   signed provider packages/checksums. Never disable TLS/checksum verification.
5. Run a real, refresh-enabled plan with state locking. CI validation and mocked
   tests do not read production and cannot prove that the plan is safe. For a
   provider-only update, **no infrastructure changes** is the expected result.
   Stop on unexpected bucket/IAM/key replacement, policy changes or destruction;
   investigate instead of adding `-target`, `-refresh=false` or `-lock=false`.

   Keep all output private, including JSON plans. Example from this root:

   ```bash
   umask 077
   review_dir=$(mktemp -d)
   terraform state pull > "$review_dir/before.tfstate"
   terraform plan -input=false -lock-timeout=5m \
     -out="$review_dir/update.tfplan" > "$review_dir/plan.log" 2>&1
   terraform show -no-color "$review_dir/update.tfplan" > "$review_dir/review.txt"
   ```

   Inspect the private review file locally. With `-detailed-exitcode`, exit 0
   means no changes, 2 means changes to review, and 1 is an error (not success).
6. Record only the nonsecret plan summary/version/platform/test results on the
   PR, require green CI and merge its reviewed head. Reinitialize from merged
   `main` with `-lockfile=readonly`. If code/state changed after the review,
   discard the old plan and review a new one. Apply only the reviewed saved
   plan (`terraform apply "$review_dir/update.tfplan"`), not an unreviewed
   auto-approved fresh plan. Even a no-change apply may persist refreshed state.
7. Confirm a subsequent `terraform plan -detailed-exitcode` returns 0. Check
   backup/heartbeat health without rotating keys or launching a full restore
   just for a provider update. Record the outcome and delete the exact temporary
   plan/log files; retain the state recovery copy in restricted recovery storage
   for the maintenance window, then dispose of it per your credential policy.

If the update fails, keep the error and state private and investigate before
retrying. Do not blindly downgrade the provider or push an old state: a newer
provider may have upgraded resource state schemas. Reverting version files is
not guaranteed to reverse that migration. Recovery must account for both actual
AWS resources and state; never force-unlock an active operation.

## Initial provisioning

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
