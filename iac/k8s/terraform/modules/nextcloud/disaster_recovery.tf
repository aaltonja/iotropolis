resource "kubernetes_service_account_v1" "backup" {
  metadata {
    name      = "nextcloud-backup"
    namespace = var.namespace
  }
}

# Allows the backup pod to kubectl exec into nextcloud-db-0 for pg_dump
resource "kubernetes_role_v1" "backup" {
  metadata {
    name      = "nextcloud-backup"
    namespace = var.namespace
  }

  rule {
    api_groups = [""]
    resources  = ["pods"]
    verbs      = ["get", "list"]
  }

  rule {
    api_groups = [""]
    resources  = ["pods/exec"]
    verbs      = ["create"]
  }
}

resource "kubernetes_role_binding_v1" "backup" {
  metadata {
    name      = "nextcloud-backup"
    namespace = var.namespace
  }

  role_ref {
    api_group = "rbac.authorization.k8s.io"
    kind      = "Role"
    name      = kubernetes_role_v1.backup.metadata.0.name
  }

  subject {
    kind      = "ServiceAccount"
    name      = kubernetes_service_account_v1.backup.metadata.0.name
    namespace = var.namespace
  }
}

removed {
  from = kubernetes_secret.nextcloud_backup_secrets

  lifecycle {
    destroy = false
  }
}

resource "kubernetes_secret_v1" "nextcloud_backup_secrets" {
  metadata {
    name      = "nextcloud-backup-secrets"
    namespace = var.namespace
  }

  data = {
    AWS_ACCESS_KEY_ID     = var.s3_backup_bucket_access_key
    AWS_SECRET_ACCESS_KEY = var.s3_backup_bucket_secret_key
  }

  type = "Opaque"
}

resource "kubernetes_config_map_v1" "nextcloud_backup_script" {
  metadata {
    name      = "nextcloud-backup-script"
    namespace = var.namespace
  }

  data = {
    "backup_export.sh" = file("${path.root}/jobs/backup_export.sh")
  }
}

resource "kubernetes_cron_job_v1" "nextcloud_backup" {
  metadata {
    name      = "nextcloud-backup"
    namespace = var.namespace
  }

  spec {
    suspend                       = true
    concurrency_policy            = "Replace"
    failed_jobs_history_limit     = 1
    schedule                      = "0 4 * * *" # 04:00 UTC, offset from hass (03:00) to avoid overlapping S3 uploads
    timezone                      = "Etc/UTC"
    starting_deadline_seconds     = 43200 # 12 hours
    successful_jobs_history_limit = 0

    job_template {
      metadata {}
      spec {
        backoff_limit = 3
        template {
          metadata {}
          spec {
            restart_policy       = "OnFailure"
            service_account_name = kubernetes_service_account_v1.backup.metadata.0.name
            container {
              name              = "nextcloud-backup"
              image             = "ghcr.io/aaltonja/iotropolis/cron-jobs:${var.backup_image_tag}"
              image_pull_policy = "IfNotPresent"
              command           = ["/bin/sh", "-c", "/scripts/backup_export.sh"]

              volume_mount {
                name       = "backup-export-script"
                mount_path = "/scripts"
              }

              env {
                name  = "NAMESPACE"
                value = var.namespace
              }

              env {
                name  = "RELEASE_NAME"
                value = var.release_name
              }

              # NOTE: Nextcloud uses a Deployment, so the pod name is not predictable.
              # Use: kubectl get pods -n nextcloud -l app.kubernetes.io/name=nextcloud -o jsonpath='{.items[0].metadata.name}'
              # to find the current pod name if running the backup manually.
              env {
                name  = "POD_LABEL_SELECTOR"
                value = "app.kubernetes.io/name=nextcloud"
              }

              env {
                name  = "AWS_STORAGE_CLASS"
                value = "STANDARD"
              }

              env {
                name  = "BACKUP_SOURCE_DIR"
                value = "/var/www/html/data"
              }

              env {
                name  = "S3_BUCKET_BASE_PATH"
                value = "${var.s3_backup_bucket_base_path}/${var.namespace}"
              }

              env {
                name = "AWS_ACCESS_KEY_ID"
                value_from {
                  secret_key_ref {
                    name = kubernetes_secret_v1.nextcloud_backup_secrets.metadata.0.name
                    key  = "AWS_ACCESS_KEY_ID"
                  }
                }
              }

              env {
                name = "AWS_SECRET_ACCESS_KEY"
                value_from {
                  secret_key_ref {
                    name = kubernetes_secret_v1.nextcloud_backup_secrets.metadata.0.name
                    key  = "AWS_SECRET_ACCESS_KEY"
                  }
                }
              }
            }

            volume {
              name = "backup-export-script"
              config_map {
                name         = kubernetes_config_map_v1.nextcloud_backup_script.metadata.0.name
                default_mode = "0755"
              }
            }
          }
        }
      }
    }
  }
}

resource "kubernetes_config_map_v1" "nextcloud_db_backup_script" {
  metadata {
    name      = "nextcloud-db-backup-script"
    namespace = var.namespace
  }

  data = {
    "postgres_backup.sh" = file("${path.root}/jobs/postgres_backup.sh")
  }
}

resource "kubernetes_cron_job_v1" "nextcloud_db_backup" {
  metadata {
    name      = "nextcloud-db-backup"
    namespace = var.namespace
  }

  spec {
    concurrency_policy            = "Replace"
    failed_jobs_history_limit     = 1
    schedule                      = "30 3 * * *" # 03:30 UTC — before nextcloud data backup (04:00)
    timezone                      = "Etc/UTC"
    starting_deadline_seconds     = 43200
    successful_jobs_history_limit = 0

    job_template {
      metadata {}
      spec {
        backoff_limit = 3
        template {
          metadata {}
          spec {
            restart_policy       = "OnFailure"
            service_account_name = kubernetes_service_account_v1.backup.metadata.0.name
            container {
              name              = "nextcloud-db-backup"
              image             = "ghcr.io/aaltonja/iotropolis/cron-jobs:${var.backup_image_tag}"
              image_pull_policy = "IfNotPresent"
              command           = ["/bin/sh", "-c", "/scripts/postgres_backup.sh"]

              volume_mount {
                name       = "postgres-backup-script"
                mount_path = "/scripts"
              }

              env {
                name  = "NAMESPACE"
                value = var.namespace
              }

              env {
                name  = "S3_BUCKET_BASE_PATH"
                value = "${var.s3_backup_bucket_base_path}/${var.namespace}"
              }

              env {
                name = "AWS_ACCESS_KEY_ID"
                value_from {
                  secret_key_ref {
                    name = kubernetes_secret_v1.nextcloud_backup_secrets.metadata.0.name
                    key  = "AWS_ACCESS_KEY_ID"
                  }
                }
              }

              env {
                name = "AWS_SECRET_ACCESS_KEY"
                value_from {
                  secret_key_ref {
                    name = kubernetes_secret_v1.nextcloud_backup_secrets.metadata.0.name
                    key  = "AWS_SECRET_ACCESS_KEY"
                  }
                }
              }
            }

            volume {
              name = "postgres-backup-script"
              config_map {
                name         = kubernetes_config_map_v1.nextcloud_db_backup_script.metadata.0.name
                default_mode = "0755"
              }
            }
          }
        }
      }
    }
  }
}
