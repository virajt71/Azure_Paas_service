output "function_app_name" {
  description = "Name of the deployed Azure Function App"
  value       = module.function_app.function_app_name
}

output "function_app_hostname" {
  description = "Default hostname of the Function App"
  value       = module.function_app.function_app_hostname
}

output "acr_login_server" {
  description = "Login server URL for the Azure Container Registry"
  value       = module.acr.login_server
}

output "static_web_app_url" {
  description = "Default hostname of the Static Web App"
  value       = module.static_web_app.default_hostname
}

output "service_bus_name" {
  description = "Name of the Service Bus namespace"
  value       = module.service_bus.servicebus_name
}
