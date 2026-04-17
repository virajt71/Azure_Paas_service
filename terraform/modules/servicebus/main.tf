resource "azurerm_servicebus_namespace" "main" {
  name                = var.namespace_name
  location            = var.location
  resource_group_name = var.resource_group_name
  sku                 = "Standard"
  tags                = var.tags
}

resource "azurerm_servicebus_queue" "main" {
  name                = var.queue_name
  namespace_id        = azurerm_servicebus_namespace.main.id
  max_delivery_count  = 5
  lock_duration       = "PT1M"
}
