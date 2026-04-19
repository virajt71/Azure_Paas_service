output "service_plan_name" {
  description = "Name of the App Service Plan"
  value       = azurerm_service_plan.this.name
}

output "service_plan_id" {
  description = "ID of the App Service Plan"
  value       = azurerm_service_plan.this.id
}

output "function_app_name" {
  description = "Name of the Linux Function App"
  value       = azurerm_linux_function_app.this.name
}

output "function_app_id" {
  description = "ID of the Linux Function App"
  value       = azurerm_linux_function_app.this.id
}

output "function_app_hostname" {
  description = "Default hostname of the Linux Function App"
  value       = azurerm_linux_function_app.this.default_hostname
}
