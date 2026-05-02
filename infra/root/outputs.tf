output "function_app_url" {
  value       = "https://${module.function_app.function_app_hostname}/api"
  description = "Base URL for the Azure Function API"
}

output "swa_hostname" {
  value       = module.static_web_app.static_web_app_host_name
  description = "Static Web App hostname"
}

output "acr_login_server" {
  value       = module.acr.login_server
  description = "ACR login server for worker image pushes"
}

output "swa_deploy_token" {
  value     = module.static_web_app.static_web_app_api_key
  sensitive = true
}

# ADD
output "namespace_id" {
  value = azurerm_servicebus_namespace.this.id
}

output "fqns" {
  value = "${azurerm_servicebus_namespace.this.name}.servicebus.windows.net"
}
