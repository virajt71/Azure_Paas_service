output "id" {
  value = azurerm_container_app.this.id
}

output "name" {
  value = azurerm_container_app.this.name
}

output "latest_revision_fqdn" {
  value = azurerm_container_app.this.latest_revision_fqdn
}

# NEW — needed by infra/root/main.tf for RBAC role assignments
output "principal_id" {
  value = azurerm_container_app.this.identity[0].principal_id
}
