output "url_portal" {
  description = "URL pública (HTTPS) del portal de trazabilidad"
  value       = local.url_portal
}

output "ip_publica_portal" {
  value = azurerm_public_ip.portal.ip_address
}

output "cuenta_respaldos" {
  value = azurerm_storage_account.respaldos.name
}

output "grupo_recursos" {
  description = "Todo lo creado en Azure vive en este grupo; tofu destroy lo elimina completo"
  value       = azurerm_resource_group.nexo.name
}
