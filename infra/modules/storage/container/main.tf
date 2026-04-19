resource "azurerm_storage_container" "this" {
  for_each = toset(var.container_names)

  name                  = each.value
  storage_account_id    = var.storage_account_id
  container_access_type = var.container_access_type   # default: "private"
}
