module "rg" {
  source   = "../modules/resource_group"
  name     = local.resource_group
  location = local.location
}

module "stgimgpipeline" {
  source              = "../modules/storage_account"
  name                = "stgimgpipeline"
  location            = module.rg.location
  resource_group_name = module.rg.resource_group_name
}

module "stgfunruntime" {
  source              = "../modules/storage_account"
  name                = "stgfunruntime"
  location            = module.rg.location
  resource_group_name = module.rg.resource_group_name
}

module "images_input" {
  source = "../modules/storage_container"
  name   = "images-input"
  sa_id  = module.stgimgpipeline.sa_id
}

module "images_output" {
  source = "../modules/storage_container"
  name   = "images-output"
  sa_id  = module.stgimgpipeline.sa_id
}

module "service_bus" {
  source              = "../modules/service_bus"
  name                = "sb-image-pipeline"
  location            = module.rg.location
  resource_group_name = module.rg.resource_group_name
  queue_name          = local.queue_name
}

module "acr" {
  source              = "../modules/acr"
  name                = "acrimgpipeline"
  location            = module.rg.location
  resource_group_name = module.rg.resource_group_name
  sku                 = "Basic"
  admin_enabled       = true
  github_pat          = var.github_pat
}

module "static_web_app" {
  source              = "../modules/static_web"
  name                = "swa-imageflow"
  location            = module.rg.location
  resource_group_name = module.rg.resource_group_name
}

module "container_app_env" {
  source              = "../modules/containerapp/env"
  log_name            = "law-image-pipeline"
  name                = "cae-image-pipeline"
  location            = module.rg.location
  resource_group_name = module.rg.resource_group_name
}

module "container_app" {
  source                       = "../modules/containerapp/app"
  resource_group_name          = module.rg.resource_group_name
  container_app_environment_id = module.container_app_env.id

  acr_login_server   = module.acr.login_server
  acr_admin_username = module.acr.admin_username
  acr_admin_password = module.acr.admin_password

  # KEDA scaler auth (conn string kept for scaler only)
  servicebus_connection_string = module.service_bus.default_primary_connection_string

  # MI-based vars (replaces conn strings in container env)
  servicebus_fqns           = module.service_bus.fqns # new output
  storage_account_name      = module.stgimgpipeline.sa_name
  servicebus_namespace_name = module.service_bus.name
  queue_name                = local.queue_name

  depends_on = [module.acr]
}

# Storage Blob Data Contributor → Container App MI
resource "azurerm_role_assignment" "ca_blob" {
  scope                = module.stgimgpipeline.sa_id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = module.container_app.principal_id
}

# Storage Table Data Contributor → Container App MI
resource "azurerm_role_assignment" "ca_table" {
  scope                = module.stgimgpipeline.sa_id
  role_definition_name = "Storage Table Data Contributor"
  principal_id         = module.container_app.principal_id
}

# Service Bus Data Receiver → Container App MI
resource "azurerm_role_assignment" "ca_sb_receive" {
  scope                = module.service_bus.namespace_id # new output
  role_definition_name = "Azure Service Bus Data Receiver"
  principal_id         = module.container_app.principal_id
}

resource "time_sleep" "wait_30_seconds" {
  depends_on = [module.static_web_app, module.stgimgpipeline, module.container_app]

  destroy_duration = "60s"
}

module "function_app" {
  source              = "../modules/function_app"
  name                = "asp-image-pipeline"
  location            = module.rg.location
  resource_group_name = module.rg.resource_group_name

  fun_app_name     = "fun-image-trigger"
  fun_storage_name = module.stgfunruntime.sa_name
  servicebus_fqns  = "${module.service_bus.name}.servicebus.windows.net"

  servicebus_connection_string = module.service_bus.default_primary_connection_string
  storage_name                 = module.stgimgpipeline.sa_name

  depends_on = [time_sleep.wait_30_seconds]
}

# Storage Blob Data Contributor → Function MI
resource "azurerm_role_assignment" "func_blob" {
  scope                = module.stgimgpipeline.sa_id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = module.function_app.principal_id
}

# Storage Table Data Contributor → Function MI
resource "azurerm_role_assignment" "func_table" {
  scope                = module.stgimgpipeline.sa_id
  role_definition_name = "Storage Table Data Contributor"
  principal_id         = module.function_app.principal_id
}

# Service Bus Data Sender → Function MI
resource "azurerm_role_assignment" "func_sb_send" {
  scope                = module.service_bus.namespace_id # add this output (see 1e)
  role_definition_name = "Azure Service Bus Data Sender"
  principal_id         = module.function_app.principal_id
}

# Storage Blob Data Contributor → Function MI (fun runtime storage)
resource "azurerm_role_assignment" "func_runtime_blob" {
  scope                = module.stgfunruntime.sa_id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = module.function_app.principal_id
}

resource "azurerm_role_assignment" "func_blob_delegator" {
  scope                = module.stgimgpipeline.sa_id
  role_definition_name = "Storage Blob Delegator"
  principal_id         = module.function_app.principal_id
}
