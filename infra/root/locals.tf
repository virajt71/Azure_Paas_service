locals {
  location       = "northeurope"
  name_prefix    = "imageflow"
  admin_username = "azureuser"
  common_tags = {
    managed_by = "terraform"
  }
}

variable "swa_location" {
  description = "Location for Static Web App (limited region support)"
  type        = string
  default     = "westeurope"
}

variable "subscription_id" {
  type = string
}

# variable "github_pat" {
#   description = "GitHub PAT for ACR task to pull private repo"
#   type        = string
#   sensitive   = true
# }
