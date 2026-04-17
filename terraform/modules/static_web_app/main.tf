resource "azurerm_static_web_app" "main" {
  name                = var.swa_name
  resource_group_name = var.resource_group_name
  location            = var.location # SWA restricted locations
  sku_tier            = "Free"
  sku_size            = "Free"
  tags                = var.tags
}
