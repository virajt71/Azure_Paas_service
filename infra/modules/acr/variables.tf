variable "name" {
  type = string
}

variable "location" {
  type = string
}

variable "resource_group_name" {
  type = string
}

variable "sku" {
  type = string
}

variable "admin_enabled" {
  type = bool
}

variable "dockerfile_path" {
  type    = string
  default = "Dockerfile"
}

variable "context_path" {
  type    = string
  default = "https://github.com/virajt71/Azure_Paas_service#develop:worker"
}

variable "github_pat" {
  type = string
}
