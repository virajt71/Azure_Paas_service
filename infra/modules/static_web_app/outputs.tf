output "staticwebapp_name" {
  description = "Name of the Static Web App"
  value       = azurerm_static_web_app.this.name
}

output "default_hostname" {
  description = "Default hostname of the Static Web App"
  value       = azurerm_static_web_app.this.default_host_name
}

output "default_host_name" {
  description = "Alias for default_hostname (backwards compatibility)"
  value       = azurerm_static_web_app.this.default_host_name
}

output "api_key" {
  description = "Deployment API key for the Static Web App"
  value       = azurerm_static_web_app.this.api_key
  sensitive   = true
}
