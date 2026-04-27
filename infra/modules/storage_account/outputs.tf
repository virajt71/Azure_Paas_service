output "sa_name" {
  value = azurerm_storage_account.this.name
}

output "sa_id" {
  value = azurerm_storage_account.this.id
}

output "sa_primary_key" {
  value = azurerm_storage_account.this.primary_access_key
}

output "sa_conn_string" {
  value = azurerm_storage_account.this.primary_connection_string
}
