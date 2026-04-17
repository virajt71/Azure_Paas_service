variable "resource_group_name" {
  description = "The name of the resource group"
  type        = string
  default     = "rg-image-pipeline"
}

variable "location" {
  description = "The Azure region to deploy to"
  type        = string
  default     = "northeurope"
}

variable "storage_account_name" {
  description = "Main storage account name"
  type        = string
  default     = "stgimgpipeline"
}

variable "fun_storage_account_name" {
  description = "Function runtime storage account name"
  type        = string
  default     = "stgfunruntime"
}

variable "service_bus_namespace" {
  description = "Service Bus namespace"
  type        = string
  default     = "sb-image-pipeline"
}

variable "queue_name" {
  description = "Service Bus queue name"
  type        = string
  default     = "image-processing-queue"
}

variable "acr_name" {
  description = "Azure Container Registry name"
  type        = string
  default     = "acrimgpipeline"
}

variable "container_env_name" {
  description = "Container Apps Environment name"
  type        = string
  default     = "cae-image-pipeline"
}

variable "container_app_name" {
  description = "Container App name"
  type        = string
  default     = "ca-image-worker"
}

variable "function_app_name" {
  description = "Function App name"
  type        = string
  default     = "fun-image-trigger"
}

variable "swa_name" {
  description = "Static Web App name"
  type        = string
  default     = "swa-imageflow"
}
