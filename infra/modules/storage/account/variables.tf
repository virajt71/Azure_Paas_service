variable "name" {
  description = "Resource group name"
  type        = string

  validation {
    condition     = can(regex("^[a-zA-Z0-9]+$", var.name))
    error_message = "Resource group name can only contain alphanumeric characters."
  }
}

variable "location" {
  description = "Azure region"
  type        = string

  validation {
    condition = contains([
      "northeurope", "westeurope", "uksouth", "ukwest"
    ], var.location)
    error_message = "Location must be a valid Azure region."
  }
}

variable "resource_group_name" {
  description = "Resource Group Name"
  type = string
}

variable "account_tier" {
  description = "SA tier"
  type = string
}

variable "account_kind" {
  description = "SA kind"
  type = string
  default = "StorageV2"
}

variable "account_replication_type" {
  description = "SA replication type"
  type = string
  default = "LRS"
}

variable "tags" {
  description = "Resource tags"
  type        = map(string)
  default     = {}
}