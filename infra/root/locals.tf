locals {
  resource_group = "rg_image"
  location       = "eastasia"
  queue_name     = "image-processing-queue"

  common_tags = {
    project     = "imageflow"
    environment = "production"
    managed_by  = "terraform"
  }
}
