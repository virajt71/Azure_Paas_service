locals {
  location       = "northeurope"
  name_prefix    = "imageflow"
  admin_username = "azureuser"
  common_tags = {
    managed_by  = "terraform"
  }
}

variable "subscription_id" {
  type = string
}
