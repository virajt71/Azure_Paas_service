resource "azurerm_service_plan" "this" {
  name                = var.name
  location            = var.location
  resource_group_name = var.resource_group_name

  os_type  = var.os_type
  sku_name = var.sku_name
}

resource "azurerm_linux_function_app" "this" {
  name                = var.function_app_name
  location            = var.location
  resource_group_name = var.resource_group_name


  service_plan_id            = azurerm_service_plan.this.id
  storage_account_name       = var.storage_account_name
  storage_account_access_key = var.primary_access_key

  site_config {
    application_stack {
      python_version = var.python_version
    }
  }

  # Optional but common: add app settings here
  # app_settings = {
  #   # Example: ensure runtime knows it's Python
  #   "FUNCTIONS_WORKER_RUNTIME" = "python"
  #   # Azure Functions runtime version 4
  #   functions_extension_version = "~4"
  #   # 
  #   AzureWebJobsStorage   = var.storage_conn
  #   SERVICE_BUS_CONN_STR  = var.sb_conn
  #   STORAGE_CONN_STR      = var.storage_conn
  #   STORAGE_ACCOUNT_NAME  = var.storage_account_name
  #   STORAGE_ACCOUNT_KEY   = var.primary_access_key
  # },

  app_settings = merge(
    {
      FUNCTIONS_WORKER_RUNTIME = "python"
      AzureWebJobsStorage      = var.runtime_storage_connection_string
      SERVICE_BUS_CONN_STR     = var.service_bus_connection_string
      STORAGE_CONN_STR         = var.storage_connection_string
      STORAGE_ACCOUNT_NAME     = var.storage_account_name
      STORAGE_ACCOUNT_KEY      = var.storage_account_key
      # APPINSIGHTS_INSTRUMENTATIONKEY = var.appinsights_instrumentation_key
    },
    # var.extra_app_settings
  )
}
