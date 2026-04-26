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

  site_config {
    application_stack {
      python_version = "3.11"
    }

    cors {
      allowed_origins = ["https://${var.default_host_name}"]
    }
  }

  app_settings = {
    FUNCTIONS_WORKER_RUNTIME    = "python"
    FUNCTIONS_EXTENSION_VERSION = "~4"
    WEBSITE_RUN_FROM_PACKAGE    = "1"
    AzureWebJobsStorage         = "DefaultEndpointsProtocol=https;AccountName=${var.fun_storage_name};AccountKey=${var.fun_storage_acces_key};EndpointSuffix=core.windows.net"
    SERVICE_BUS_CONN_STR        = var.servicebus_connection_string
    STORAGE_CONN_STR            = var.storage_connection_string
    STORAGE_ACCOUNT_NAME        = var.storage_name
    STORAGE_ACCOUNT_KEY         = var.storage_acces_key
  }
}
