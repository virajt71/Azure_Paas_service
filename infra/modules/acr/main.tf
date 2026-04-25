resource "azurerm_container_registry" "this" {
  name                = var.name
  location            = var.location
  resource_group_name = var.resource_group_name

  sku           = var.sku
  admin_enabled = var.admin_enabled
}

resource "azurerm_container_registry_task" "this" {
  name                  = "acr_task"
  container_registry_id = azurerm_container_registry.this.id

  platform {
    os = "Linux"
  }

  docker_step {
    dockerfile_path = var.dockerfile_path
    context_path    = var.context_path
    # If repo is private, use a PAT (store it securely!)
    context_access_token = var.github_pat
    image_names          = ["image-worker:latest"]
  }
}

resource "azurerm_container_registry_task_schedule_run_now" "this" {
  container_registry_task_id = azurerm_container_registry_task.this.id

  lifecycle {
    replace_triggered_by = [azurerm_container_registry_task.this]
  }
}
