variable "resource_group_name" {
  type = string
}

variable "location" {
  type = string
}

variable "function_app_name" {
  type = string
}

variable "fun_storage_conn_str" {
  type      = string
  sensitive = true
}

variable "storage_conn_str" {
  type      = string
  sensitive = true
}

variable "storage_account_name" {
  type = string
}

variable "storage_account_key" {
  type      = string
  sensitive = true
}

variable "service_bus_conn_str" {
  type      = string
  sensitive = true
}

variable "swa_hostname" {
  type = string
}

variable "tags" {
  type = map(string)
}
