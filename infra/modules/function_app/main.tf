resource "azurerm_service_plan" "this" {
  name                = var.name
  location            = var.location
  resource_group_name = var.resource_group_name
  os_type             = "Linux"
  sku_name            = "Y1"
}

resource "azurerm_linux_function_app" "this" {
  name                 = var.fun_app_name
  location             = var.location
  resource_group_name  = var.resource_group_name
  storage_account_name = var.fun_storage_name
  service_plan_id      = azurerm_service_plan.this.id

  functions_extension_version = "~4"

  identity {
    type = "SystemAssigned"
  }

  site_config {
    application_stack {
      python_version = "3.11"
    }
  }

  app_settings = {
    FUNCTIONS_WORKER_RUNTIME              = "python"
    AzureWebJobsStorage__accountName      = var.fun_storage_name # MI-based, no key
    SERVICE_BUS_FULLY_QUALIFIED_NAMESPACE = var.servicebus_fqns
    STORAGE_ACCOUNT_NAME                  = var.storage_name

  }
}
