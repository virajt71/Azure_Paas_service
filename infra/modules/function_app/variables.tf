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

variable "fun_storage_acces_key" {
  type = string
}

variable "servicebus_connection_string" {
  type = string
}

variable "storage_connection_string" {
  type = string
}

variable "storage_name" {
  type = string
}

variable "storage_acces_key" {
  type = string
}

variable "allowed_origin" {
  type        = string
  description = "Exact origin to allow, e.g. https://zealous-hill-078f1a100.7.azurestaticapps.net"
  default = "*"
}