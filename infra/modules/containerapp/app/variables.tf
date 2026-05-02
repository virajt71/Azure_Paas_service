variable "name" {
  type    = string
  default = "ca-image-worker"
}

variable "resource_group_name" {
  type = string
}

variable "container_app_environment_id" {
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

# KEDA scaler auth only — not passed into container env
variable "servicebus_connection_string" {
  type      = string
  sensitive = true
}

# NEW — replaces storage_connection_string; passed as plain env var to container
variable "storage_account_name" {
  type = string
}

# NEW — replaces servicebus_connection_string in container env
variable "servicebus_fqns" {
  type        = string
  description = "Service Bus fully qualified namespace, e.g. sb-image-pipeline.servicebus.windows.net"
}

variable "servicebus_namespace_name" {
  type = string
}

variable "queue_name" {
  type = string
}

variable "image_tag" {
  type    = string
  default = "latest"
}

variable "min_replicas" {
  type    = number
  default = 0
}

variable "max_replicas" {
  type    = number
  default = 10
}

variable "cpu" {
  type    = number
  default = 0.5
}

variable "memory" {
  type    = string
  default = "1Gi"
}

variable "keda_message_count" {
  type    = number
  default = 5
}

variable "keda_activation_message_count" {
  type    = number
  default = 1
}
