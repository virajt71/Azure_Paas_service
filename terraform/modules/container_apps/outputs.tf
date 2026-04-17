output "app_fqdn" {
  value = azurerm_container_app.worker.latest_revision_fqdn
}

output "environment_id" {
  value = azurerm_container_app_environment.main.id
}
