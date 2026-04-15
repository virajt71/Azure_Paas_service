output "servicebus_name" {
  value = azurerm_servicebus_namespace.this.name
}

output "servicebus_id" {
  value = azurerm_servicebus_namespace.this.id
}