resource "azurerm_service_plan" "main" {
  name                = "${var.function_app_name}-plan"
  resource_group_name = var.resource_group_name
  location            = var.location
  os_type             = "Linux"
  sku_name            = "Y1" # Consumption
  tags                = var.tags
}

resource "azurerm_linux_function_app" "main" {
  name                = var.function_app_name
  resource_group_name = var.resource_group_name
  location            = var.location

  storage_account_name       = var.storage_account_name # This is for the function app code/logs? 
  # Actually the original script used $FUN_STORAGE for the function app itself.
  # "az functionapp create --storage-account $FUN_STORAGE"
  # I'll use the fun_storage_conn_str to derive the name if needed, but I passed storage_account_name as a variable.
  # Let me check the root main.tf wiring.
  # fun_storage_conn_str is module.storage.fun_connection_string
  
  service_plan_id            = azurerm_service_plan.main.id
  
  # The original script settings:
  # 'AzureWebJobsStorage='\$STORAGE_CONN \
  # 'SERVICE_BUS_CONN_STR='\$SB_CONN \
  # 'STORAGE_CONN_STR='\$STORAGE_CONN \
  # 'STORAGE_ACCOUNT_NAME='\$STORAGE_ACCOUNT \
  # 'STORAGE_ACCOUNT_KEY='\$STORAGE_KEY \
  
  app_settings = {
    "AzureWebJobsStorage"  = var.fun_storage_conn_str
    "SERVICE_BUS_CONN_STR" = var.service_bus_conn_str
    "STORAGE_CONN_STR"     = var.storage_conn_str
    "STORAGE_ACCOUNT_NAME" = var.storage_account_name
    "STORAGE_ACCOUNT_KEY"  = var.storage_account_key
    "FUNCTIONS_WORKER_RUNTIME" = "python"
  }

  site_config {
    application_stack {
      python_version = "3.11"
    }
    cors {
      allowed_origins = ["https://${var.swa_hostname}"]
    }
  }

  tags = var.tags
}
