output "servicebus_name" {
  value = azurerm_servicebus_namespace.this.name
}

output "servicebus_id" {
  value = azurerm_servicebus_namespace.this.id
}

output "primary_connection_string" {
  value     = azurerm_servicebus_namespace.this.default_primary_connection_string
  sensitive = true
}
