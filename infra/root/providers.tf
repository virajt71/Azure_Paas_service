terraform {
  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~>4.0"
    }
    time = {
      source  = "hashicorp/time"
      version = "0.13.1"
    }
  }

  backend "azurerm" {
    resource_group_name  = "rg-tfstate"
    storage_account_name = "stgtfstateimgflow"
    container_name       = "tfstate"
    key                  = "imageflow/terraform.tfstate"
  }
}

provider "azurerm" {
  features {}
}
