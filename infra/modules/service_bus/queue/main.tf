resource "azurerm_servicebus_queue" "this" {
  name         = var.name
  namespace_id = var.servicebus_namespace_id

  max_delivery_count                   = var.max_delivery_count # default: 5
  lock_duration                        = var.lock_duration      # default: PT1M
  dead_lettering_on_message_expiration = var.dead_letter_on_expiration
}
