# infra/root/outputs.tf
output "function_app_name" {
  value = module.function_app.function_app_name
}

output "acr_login_server" {
  value = module.acr.login_server
}

output "static_web_app_url" {
  value = module.static_web_app.default_host_name
}
