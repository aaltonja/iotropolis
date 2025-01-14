resource "kubernetes_manifest" "mosquitto_configmap" {
  manifest = yamldecode(templatefile("${path.module}/configmap.yaml", {
    namespace            = kubernetes_namespace.mosquitto.metadata[0].name
    release_name         = var.release_name
    persistence_location = "/${release_name}/data/"
    log_dest             = "/${release_name}/log/${release_name}.log"
    mqtt_port            = var.mqtt_port
    websocket_port       = var.websocket_port
  }))
}