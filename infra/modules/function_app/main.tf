resource "azurerm_service_plan" "this" {
  name                = var.name
  location            = var.location
  resource_group_name = var.resource_group_name
  os_type             = "Linux"
  sku_name            = "Y1"
}

resource "azurerm_linux_function_app" "this" {
  name                       = var.fun_app_name
  location                   = var.location
  resource_group_name        = var.resource_group_name
  storage_account_name       = var.fun_storage_name
  storage_account_access_key = var.fun_storage_acces_key
  service_plan_id            = azurerm_service_plan.this.id

  functions_extension_version = "~4"

  identity {
    type = "SystemAssigned"
  }

  site_config {
    application_stack {
      python_version = "3.11"
    }

    cors {
      allowed_origins = [var.allowed_origin]
    }
  }

  app_settings = {
    FUNCTIONS_WORKER_RUNTIME       = "python"
    AzureWebJobsStorage            = "DefaultEndpointsProtocol=https;AccountName=${var.fun_storage_name};AccountKey=${var.fun_storage_acces_key};EndpointSuffix=core.windows.net"
    SERVICE_BUS_NAMESPACE          = var.servicebus_namespace_name
    STORAGE_ACCOUNT_URL            = "https://${var.storage_name}.blob.core.windows.net"
    TABLE_ACCOUNT_URL              = "https://${var.storage_name}.table.core.windows.net"
    STORAGE_ACCOUNT_NAME           = var.storage_name
    ALLOWED_ORIGINS               = var.allowed_origin
    STORAGE_ACCOUNT__blobServiceUri = "https://${var.storage_name}.blob.core.windows.net"
    STORAGE_ACCOUNT__queueServiceUri = "https://${var.storage_name}.queue.core.windows.net"
    STORAGE_ACCOUNT__tableServiceUri = "https://${var.storage_name}.table.core.windows.net"
  }
}
