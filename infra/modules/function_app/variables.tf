variable "name" {
  description = "Service plan name"
  type        = string
}

variable "location" {
  description = "location"
  type        = string
}

variable "resource_group_name" {
  description = "Resource group name"
  type        = string
}

variable "os_type" {
  description = ""
  type        = string
  default     = "Linux"
}

variable "sku_name" {
  description = "SKU plan"
  type        = string
  default     = "Y1"
}

variable "function_app_name" {
  description = "function app name"
  type        = string
}

variable "storage_account_name" {
  description = "SA name"
  type        = string
}

variable "primary_access_key" {
  description = "SA SAS"
  type        = string
}

variable "python_version" {
  description = "python version"
  type        = string
  default     = "3.11"
}

variable "runtime_storage_connection_string" {
  description = "storage connection"
  type        = string
}

variable "service_bus_connection_string" {
  description = "service bus connection"
  type        = string
}

variable "storage_connection_string" {
  description = "storage connection string"
  type        = string
}

variable "storage_account_key" {
  description = "storage account key"
  type        = string
}
