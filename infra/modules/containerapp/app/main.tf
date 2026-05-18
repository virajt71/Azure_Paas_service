resource "azurerm_container_app" "this" {
  name                         = var.name
  resource_group_name          = var.resource_group_name
  container_app_environment_id = var.container_app_environment_id
  revision_mode                = "Single"

  identity {
    type = "SystemAssigned"
  }

  registry {
    server               = var.acr_login_server
    username             = var.acr_admin_username
    password_secret_name = "acr-password"
  }

  secret {
    name  = "acr-password"
    value = var.acr_admin_password
  }

  template {
    min_replicas = var.min_replicas
    max_replicas = var.max_replicas

    container {
      name   = "image-worker"
      image  = "${var.acr_login_server}/image-worker:${var.image_tag}"
      cpu    = var.cpu
      memory = var.memory

      env {
        name  = "SERVICE_BUS_NAMESPACE"
        value = var.servicebus_namespace_name
      }

      env {
        name  = "TABLE_ACCOUNT_URL"
        value = "https://${var.storage_name}.table.core.windows.net"
      }

      env {
        name  = "STORAGE_ACCOUNT_URL"
        value = "https://${var.storage_name}.blob.core.windows.net"
      }

      env {
        name  = "STORAGE_ACCOUNT_NAME"
        value = var.storage_name
      }
    }

    custom_scale_rule {
      name             = "servicebus-scaler"
      custom_rule_type = "azure-servicebus"

      authentication {
        trigger_parameter = "connection"
        identity          = "system"
      }

      metadata = {
        queueName              = var.queue_name
        namespace              = var.servicebus_namespace_name
        messageCount           = tostring(var.keda_message_count)
        activationMessageCount = tostring(var.keda_activation_message_count)
      }
    }
  }
}
