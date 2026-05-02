variable "name" {
  type = string
}

variable "location" {
  type = string
}

variable "resource_group_name" {
  type = string
}

variable "fun_app_name" {
  type = string
}

variable "fun_storage_name" {
  type = string
}

variable "servicebus_fqns" {
  type        = string
  description = "Service Bus fully qualified namespace, e.g. sb-image-pipeline.servicebus.windows.net"
}

variable "servicebus_connection_string" {
  type = string
}

variable "storage_name" {
  type = string
}


variable "allowed_origin" {
  type        = string
  description = "Exact origin to allow, e.g. https://zealous-hill-078f1a100.7.azurestaticapps.net"
  default     = "*"
}
