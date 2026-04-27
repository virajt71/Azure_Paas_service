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

  servicebus_connection_string = module.service_bus.default_primary_connection_string
  storage_connection_string    = module.stgimgpipeline.sa_conn_string
  servicebus_namespace_name    = module.service_bus.name
  queue_name                   = local.queue_name

  depends_on = [module.acr]
}

resource "time_sleep" "wait_30_seconds" {
  depends_on = [module.static_web_app, module.stgfunruntime]

  destroy_duration = "60s"
}

module "function_app" {
  source              = "../modules/function_app"
  name                = "asp-image-pipeline"
  location            = module.rg.location
  resource_group_name = module.rg.resource_group_name

  fun_app_name          = "fun-image-trigger"
  fun_storage_name      = module.stgfunruntime.sa_name
  fun_storage_acces_key = module.stgfunruntime.sa_primary_key

  default_host_name = module.static_web_app.static_web_app_host_name

  servicebus_connection_string = module.service_bus.default_primary_connection_string
  storage_connection_string    = module.stgimgpipeline.sa_conn_string
  storage_name                 = module.stgimgpipeline.sa_name
  storage_acces_key            = module.stgimgpipeline.sa_primary_key

  depends_on = [time_sleep.wait_30_seconds]
}
