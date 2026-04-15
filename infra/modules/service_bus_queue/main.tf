resource "azurerm_servicebus_queue" "this" {
  name         = var.name
  namespace_id = var.ServiceBus_namespace_id
}