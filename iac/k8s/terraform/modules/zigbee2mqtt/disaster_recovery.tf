removed {
  from = kubernetes_secret.z2m_backup_secrets

  lifecycle {
    destroy = false
  }
}

resource "kubernetes_secret_v1" "z2m_backup_secrets" {
  metadata {
    name      = "z2m-backup-secrets"
    namespace = var.namespace
  }

  data = {
    AWS_ACCESS_KEY_ID     = var.s3_backup_bucket_access_key
    AWS_SECRET_ACCESS_KEY = var.s3_backup_bucket_secret_key
  }

  type = "Opaque"
}

resource "kubernetes_config_map_v1" "z2m_backup_script" {
  metadata {
    name      = "z2m-backup-script"
    namespace = var.namespace
  }

  data = {
    "backup_export.sh" = file("${path.root}/jobs/backup_export.sh")
  }
}

resource "kubernetes_cron_job_v1" "z2m_backup" {
  metadata {
    name      = "z2m-backup"
    namespace = var.namespace
  }

  spec {
    suspend                       = true
    concurrency_policy            = "Replace"
    failed_jobs_history_limit     = 1
    schedule                      = "0 3 * * *"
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
            restart_policy = "OnFailure"
            container {
              name              = "z2m-backup"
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

              env {
                name  = "TARGET_POD"
                value = "${var.release_name}-0"
              }

              env {
                name  = "AWS_STORAGE_CLASS"
                value = "STANDARD"
              }

              env {
                name  = "BACKUP_SOURCE_DIR"
                value = "data"
              }

              env {
                name  = "S3_BUCKET_BASE_PATH"
                value = "${var.s3_backup_bucket_base_path}/${var.namespace}"
              }

              env {
                name = "AWS_ACCESS_KEY_ID"
                value_from {
                  secret_key_ref {
                    name = kubernetes_secret_v1.z2m_backup_secrets.metadata.0.name
                    key  = "AWS_ACCESS_KEY_ID"
                  }
                }
              }

              env {
                name = "AWS_SECRET_ACCESS_KEY"
                value_from {
                  secret_key_ref {
                    name = kubernetes_secret_v1.z2m_backup_secrets.metadata.0.name
                    key  = "AWS_SECRET_ACCESS_KEY"
                  }
                }
              }
            }

            volume {
              name = "backup-export-script"
              config_map {
                name         = kubernetes_config_map_v1.z2m_backup_script.metadata.0.name
                default_mode = "0744"
              }
            }
          }
        }
      }
    }
  }

}