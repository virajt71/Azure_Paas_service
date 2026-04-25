resource "azurerm_storage_container" "this" {
  name                  = var.name
  storage_account_id    = var.sa_id
  container_access_type = "private"
}
