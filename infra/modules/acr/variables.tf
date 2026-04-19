variable "name" {
  description = "ACR name"
  type        = string
}

variable "location" {
  description = "location"
  type        = string
}

variable "resource_group_name" {
  description = "Resource Group Name"
  type        = string
}

variable "sku" {
  description = "ACR sku"
  type        = string
}

variable "admin_enabled" {
  description = "enable admin user"
  type        = bool
}

variable "os" {
  description = "container platform OS"
  type        = string
  default     = "Linux"
}

variable "dockerfile_path" {
  description = "Dockerfile location"
  type        = string
}

variable "context_path" {
  description = "Repo URL"
  type        = string
}

variable "github_pat" {
  description = "Github PAT access token"
  type        = string
  sensitive   = true
}

variable "image_names" {
  type = list(string)
}
