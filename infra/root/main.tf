module "resource_group" {
  source = "../modules/resource_group"

  name     = "${local.name_prefix}-rg"
  location = local.location
  tags     = local.common_tags
}

module "stgimgpipeline" {
  source = "../modules/storage/account"

  name                = "stgimgpipeline"
  location            = local.location
  resource_group_name = module.resource_group.name
  account_tier        = "Standard"
}

module "images-input_container" {
  source = "../modules/storage/container"

  name               = "images-input"
  storage_account_id = module.stgimgpipeline.storage_account_id
}

module "images-output_container" {
  source = "../modules/storage/container"

  name               = "images-output"
  storage_account_id = module.stgimgpipeline.storage_account_id
}

module "stgfunruntime" {
  source = "../modules/storage/account"

  name                = "stgfunruntime"
  location            = local.location
  resource_group_name = module.resource_group.name
  account_tier        = "Standard"
}

module "service_bus" {
  source = "../modules/service_bus/bus"

  name                = "sb-image-pipeline"
  location            = module.resource_group.location
  resource_group_name = module.resource_group.name
  sku                 = "Standard"
}

module "service_queue" {
  source = "../modules/service_bus/queue"

  name                    = "image-processing-queue"
  ServiceBus_namespace_id = module.service_bus.servicebus_id
}

variable "github_pat" {
  description = "Github PAT access token"
  type        = string
  sensitive   = true
}

module "acr" {
  source = "../modules/acr"

  name                = "acrimgpipeline"
  location            = module.resource_group.location
  resource_group_name = module.resource_group.name
  sku                 = "Basic"
  admin_enabled       = true

  dockerfile_path = "Dockerfile"
  context_path    = "https://github.com/virajt71/Azure_Paas_service#develop:worker"
  github_pat      = var.github_pat
  image_names     = ["image-worker:{{.Run.ID}}"]
}

module "container_app_env" {
  source = "../modules/containerapp/env"

  name                = "cae-image-pipeline"
  location            = module.resource_group.location
  resource_group_name = module.resource_group.name
}

module "static_web_app" {
  source = "../modules/static_web_app"

  name                = "swa-imageflow"
  location            = "westeurope"
  resource_group_name = module.resource_group.name
}

module "function_app" {
  source = "../modules/function_app"

  name                = "service-plan"
  location            = module.resource_group.location
  resource_group_name = module.resource_group.name

  function_app_name    = "fun-image-trigger"
  storage_account_name = module.stgfunruntime.Storage_account_name
  primary_access_key   = module.stgfunruntime.primary_access_key

  runtime_storage_connection_string = module.stgfunruntime.primary_connection_string
  service_bus_connection_string     = module.service_bus.primary_connection_string
  storage_connection_string         = module.stgimgpipeline.primary_connection_string
  storage_account_key               = module.stgfunruntime.primary_access_key
}
