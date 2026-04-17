resource "azurerm_log_analytics_workspace" "main" {
  name                = "${var.container_env_name}-law"
  location            = var.location
  resource_group_name = var.resource_group_name
  sku                 = "PerGB2018"
  retention_in_days   = 30
  tags                = var.tags
}

resource "azurerm_container_app_environment" "main" {
  name                       = var.container_env_name
  location                   = var.location
  resource_group_name        = var.resource_group_name
  log_analytics_workspace_id = azurerm_log_analytics_workspace.main.id
  tags                       = var.tags
}

resource "azurerm_container_app" "worker" {
  name                         = var.container_app_name
  container_app_environment_id = azurerm_container_app_environment.main.id
  resource_group_name          = var.resource_group_name
  revision_mode                = "Single"

  registry {
    server               = var.acr_login_server
    username             = var.acr_admin_username
    password_secret_name = "acr-password"
  }

  secret {
    name  = "acr-password"
    value = var.acr_admin_password
  }

  secret {
    name  = "sb-conn"
    value = var.service_bus_conn_str
  }

  secret {
    name  = "storage-conn"
    value = var.storage_conn_str
  }

  template {
    container {
      name   = "worker"
      image  = var.worker_image
      cpu    = 0.5
      memory = "1Gi"

      env {
        name        = "SERVICE_BUS_CONN_STR"
        secret_name = "sb-conn"
      }

      env {
        name        = "STORAGE_CONN_STR"
        secret_name = "storage-conn"
      }
    }

    min_replicas = 0
    max_replicas = 10

    custom_scale_rule {
      name             = "servicebus-scaler"
      custom_rule_type = "azure-servicebus"
      metadata = {
        queueName              = var.queue_name
        namespace              = var.service_bus_namespace
        messageCount           = "5"
        activationMessageCount = "1"
      }
      authentication {
        secret_name       = "sb-conn"
        trigger_parameter = "connection"
      }
    }
  }

  tags = var.tags
}
