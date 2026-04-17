output "main_connection_string" {
  value     = azurerm_storage_account.main.primary_connection_string
  sensitive = true
}

output "main_account_key" {
  value     = azurerm_storage_account.main.primary_access_key
  sensitive = true
}

output "fun_connection_string" {
  value     = azurerm_storage_account.fun.primary_connection_string
  sensitive = true
}

output "images_input_container" {
  value = azurerm_storage_container.input.name
}

output "images_output_container" {
  value = azurerm_storage_container.output.name
}
