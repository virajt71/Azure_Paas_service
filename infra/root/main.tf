module "resource_group" {
  source = "../modules/resource_group"

  name     = "${local.name_prefix}-rg"
  location = local.location
  tags     = local.common_tags
}

module "stgimgpipeline" {
  source = "../modules/storage_account"

  name                = "stgimgpipeline"
  location            = local.location
  resource_group_name = module.resource_group.name
  account_tier        = "Standard"
}

module "stgfunruntime" {
  source = "../modules/storage_account"

  name                = "stgfunruntime"
  location            = local.location
  resource_group_name = module.resource_group.name
  account_tier        = "Standard"
}

module "service_bus" {
  source = "../modules/service_bus"

  name                = "sb-image-pipeline"
  location            = module.resource_group.location
  resource_group_name = module.resource_group.name
  sku                 = "Standard"
}

module "service_queue" {
  source = "../modules/service_bus_queue"

  name                    = "image-processing-queue"
  ServiceBus_namespace_id = module.service_bus.servicebus_id
}

variable "github_pat" {
  description = "Github PAT access token"
  type      = string
  sensitive = true
}

module "acr" {
  source = "../modules/acr"

  name                = "acrimgpipeline"
  location            = module.resource_group.location
  resource_group_name = module.resource_group.name
  sku                 = "Basic"
  admin_enabled       = true

  dockerfile_path = "worker/Dockerfile"
  context_path    = "https://github.com/virajt71/Azure_Paas_service#develop:worker"
  github_pat      = var.github_pat
  image_names     = ["image-worker:{{.Run.ID}}"] 
}

module "static_web_app" {
  source = "../modules/static_web_app"

  name                = "swa-imageflow"
  location            = "westeurope"
  resource_group_name = module.resource_group.name

}