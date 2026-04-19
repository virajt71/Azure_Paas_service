variable "name" {
  description = "ServiceBus name"
  type        = string
}

variable "servicebus_namespace_id" {
  description = "Resource location"
  type        = string
}

variable "max_delivery_count" {
  description = "max delivery count"
  type        = string
}

variable "lock_duration" {
  description = "lock duration"
  type        = string
}

variable "dead_letter_on_expiration" {
  description = "dead_letter_on_expiration"
  type        = string
}
