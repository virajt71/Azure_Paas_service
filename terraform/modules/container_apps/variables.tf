variable "resource_group_name" {
  type = string
}

variable "location" {
  type = string
}

variable "container_env_name" {
  type = string
}

variable "container_app_name" {
  type = string
}

variable "acr_login_server" {
  type = string
}

variable "acr_admin_username" {
  type = string
}

variable "acr_admin_password" {
  type      = string
  sensitive = true
}

variable "worker_image" {
  type = string
}

variable "service_bus_conn_str" {
  type      = string
  sensitive = true
}

variable "storage_conn_str" {
  type      = string
  sensitive = true
}

variable "queue_name" {
  type = string
}

variable "service_bus_namespace" {
  type = string
}

variable "tags" {
  type = map(string)
}
