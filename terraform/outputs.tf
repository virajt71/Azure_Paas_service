output "frontend_url" {
  description = "Static Web App public hostname"
  value       = "https://${module.static_web_app.default_hostname}"
}

output "api_url" {
  description = "Function App API base URL"
  value       = "https://${module.function_app.default_hostname}/api"
}

output "swa_deploy_token" {
  description = "Deployment token for Static Web App"
  value       = module.static_web_app.deploy_token
  sensitive   = true
}

output "smoke_test_command" {
  description = "Command to test the uploaded image processing"
  value       = "curl -X POST https://${module.function_app.default_hostname}/api/upload -F 'images=@./test.jpg' -F 'operation=resize' -F 'format=webp' -F 'width=800'"
}
