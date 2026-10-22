removed {
  from = kubernetes_secret.hass_backup_secrets

  lifecycle {
    destroy = false
  }
}

resource "kubernetes_secret_v1" "hass_backup_secrets" {
  metadata {
    name      = "hass-backup-secrets"
    namespace = var.namespace
  }

  data = {
    AWS_ACCESS_KEY_ID     = var.s3_backup_bucket_access_key
    AWS_SECRET_ACCESS_KEY = var.s3_backup_bucket_secret_key
  }

  type = "Opaque"
}

resource "kubernetes_config_map_v1" "hass_backup_script" {
  metadata {
    name      = "hass-backup-script"
    namespace = var.namespace
  }

  data = {
    "backup_export.sh" = file("${path.root}/jobs/backup_export.sh")
  }
}

resource "kubernetes_cron_job_v1" "hass_backup" {
  metadata {
    name      = "hass-backup"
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
        backoff_limit = 3 # This is the default value
        template {
          metadata {}
          spec {
            restart_policy = "OnFailure"
            container {
              name              = "hass-backup"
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
                name  = "CONTAINER_NAME"
                value = "home-assistant"
              }

              env {
                name  = "BACKUP_SOURCE_DIR"
                value = "backups"
              }

              env {
                name  = "S3_BUCKET_BASE_PATH"
                value = "${var.s3_backup_bucket_base_path}/${var.namespace}"
              }

              env {
                name = "AWS_ACCESS_KEY_ID"
                value_from {
                  secret_key_ref {
                    name = kubernetes_secret_v1.hass_backup_secrets.metadata.0.name
                    key  = "AWS_ACCESS_KEY_ID"
                  }
                }
              }

              env {
                name = "AWS_SECRET_ACCESS_KEY"
                value_from {
                  secret_key_ref {
                    name = kubernetes_secret_v1.hass_backup_secrets.metadata.0.name
                    key  = "AWS_SECRET_ACCESS_KEY"
                  }
                }
              }
            }

            volume {
              name = "backup-export-script"
              config_map {
                name         = kubernetes_config_map_v1.hass_backup_script.metadata.0.name
                default_mode = "0744"
              }
            }
          }
        }
      }
    }
  }

}

#JOB_NAME=$(kubectl create job --from=cronjob/hass-backup hass-backup-$(date +%s) -n hass -o jsonpath='{.metadata.name}')
#POD_NAME=$(kubectl get pods -n hass -l job-name=$JOB_NAME -o jsonpath='{.items[0].metadata.name}')
#kubectl logs -f $POD_NAME -n hass
#kubectl delete job $JOB_NAME -n hass