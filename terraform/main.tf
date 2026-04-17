terraform {
  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "4.68.0"
    }
  }
  backend "local" {}
}

provider "azurerm" {
  features {}
}

resource "azurerm_resource_group" "main" {
  name     = var.resource_group_name
  location = var.location
  tags     = local.common_tags
}

module "storage" {
  source                   = "./modules/storage"
  resource_group_name      = azurerm_resource_group.main.name
  location                 = azurerm_resource_group.main.location
  storage_account_name     = var.storage_account_name
  fun_storage_account_name = var.fun_storage_account_name
  tags                     = local.common_tags
}

module "servicebus" {
  source              = "./modules/servicebus"
  resource_group_name = azurerm_resource_group.main.name
  location            = azurerm_resource_group.main.location
  namespace_name      = var.service_bus_namespace
  queue_name          = var.queue_name
  tags                = local.common_tags
}

module "acr" {
  source              = "./modules/acr"
  resource_group_name = azurerm_resource_group.main.name
  location            = azurerm_resource_group.main.location
  acr_name            = var.acr_name
  tags                = local.common_tags
}

module "static_web_app" {
  source              = "./modules/static_web_app"
  resource_group_name = azurerm_resource_group.main.name
  location            = "westeurope" # SWA has limited locations, usually westeurope for northeurope projects
  swa_name            = var.swa_name
  tags                = local.common_tags
}

module "container_apps" {
  source                = "./modules/container_apps"
  resource_group_name   = azurerm_resource_group.main.name
  location              = azurerm_resource_group.main.location
  container_env_name    = var.container_env_name
  container_app_name    = var.container_app_name
  acr_login_server      = module.acr.login_server
  acr_admin_username    = module.acr.admin_username
  acr_admin_password    = module.acr.admin_password
  worker_image          = "${module.acr.login_server}/image-worker:latest"
  service_bus_conn_str  = module.servicebus.connection_string
  storage_conn_str      = module.storage.main_connection_string
  queue_name            = module.servicebus.queue_name
  service_bus_namespace = module.servicebus.namespace_name
  tags                  = local.common_tags

  depends_on = [module.acr, module.servicebus, module.storage]
}

module "function_app" {
  source                = "./modules/function_app"
  resource_group_name   = azurerm_resource_group.main.name
  location              = azurerm_resource_group.main.location
  function_app_name     = var.function_app_name
  fun_storage_conn_str  = module.storage.fun_connection_string
  storage_conn_str      = module.storage.main_connection_string
  storage_account_name  = var.storage_account_name
  storage_account_key   = module.storage.main_account_key
  service_bus_conn_str  = module.servicebus.connection_string
  swa_hostname          = module.static_web_app.default_hostname
  tags                  = local.common_tags

  depends_on = [module.storage, module.servicebus, module.static_web_app]
}
