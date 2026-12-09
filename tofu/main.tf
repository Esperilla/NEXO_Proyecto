locals {
  # Etiquetas obligatorias en todos los recursos: permiten rastrear el costo y saber quién lo creó
  etiquetas = {
    proyecto       = "nexo-como-codigo"
    empresa        = "grupo-sierra-verde"
    centro_costo   = "ti-xalapa"
    ambiente       = "laboratorio"
    gestionado_por = "opentofu"
  }
  nombre     = "nexo-portal"
  contenedor = "respaldos"
  fqdn       = "${var.prefijo}-portal.${var.region}.cloudapp.azure.com"
  url_portal = "https://${local.fqdn}"
  portal_dir = "${path.module}/../portal"
}

resource "azurerm_resource_group" "nexo" {
  name     = "rg-nexo-sierraverde"
  location = var.region
  tags     = local.etiquetas
}

# ---------------- Red ----------------
resource "azurerm_virtual_network" "nexo" {
  name                = "vnet-nexo"
  address_space       = [var.red_nube]
  location            = azurerm_resource_group.nexo.location
  resource_group_name = azurerm_resource_group.nexo.name
  tags                = local.etiquetas
}

resource "azurerm_subnet" "portal" {
  name                 = "snet-portal"
  resource_group_name  = azurerm_resource_group.nexo.name
  virtual_network_name = azurerm_virtual_network.nexo.name
  address_prefixes     = [cidrsubnet(var.red_nube, 1, 0)]
}

# Reglas mínimas: HTTPS/HTTP al portal desde internet y WireGuard SOLO desde la IP del laboratorio.
# No hay SSH ni PostgreSQL expuestos: la administración entra por el túnel.
resource "azurerm_network_security_group" "portal" {
  name                = "nsg-portal"
  location            = azurerm_resource_group.nexo.location
  resource_group_name = azurerm_resource_group.nexo.name
  tags                = local.etiquetas

  security_rule {
    name                       = "https"
    priority                   = 100
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "443"
    source_address_prefix      = "Internet"
    destination_address_prefix = "*"
  }
  security_rule {
    name                       = "http-acme"
    priority                   = 110
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "80"
    source_address_prefix      = "Internet"
    destination_address_prefix = "*"
  }
  security_rule {
    name                       = "wireguard-lab"
    priority                   = 120
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Udp"
    source_port_range          = "*"
    destination_port_range     = "51820"
    source_address_prefix      = "${var.ip_publica_lab}/32"
    destination_address_prefix = "*"
  }
}

resource "azurerm_subnet_network_security_group_association" "portal" {
  subnet_id                 = azurerm_subnet.portal.id
  network_security_group_id = azurerm_network_security_group.portal.id
}

resource "azurerm_public_ip" "portal" {
  name                = "pip-portal"
  location            = azurerm_resource_group.nexo.location
  resource_group_name = azurerm_resource_group.nexo.name
  allocation_method   = "Static"
  sku                 = "Standard"
  domain_name_label   = "${var.prefijo}-portal"
  tags                = local.etiquetas
}

resource "azurerm_network_interface" "portal" {
  name                = "nic-portal"
  location            = azurerm_resource_group.nexo.location
  resource_group_name = azurerm_resource_group.nexo.name
  tags                = local.etiquetas

  ip_configuration {
    name                          = "principal"
    subnet_id                     = azurerm_subnet.portal.id
    private_ip_address_allocation = "Static"
    private_ip_address            = cidrhost(cidrsubnet(var.red_nube, 1, 0), 4)
    public_ip_address_id          = azurerm_public_ip.portal.id
  }
}

# ---------------- Túnel WireGuard: llaves generadas por código ----------------
resource "wireguard_asymmetric_key" "nube" {}
resource "wireguard_asymmetric_key" "lab" {}

# ---------------- Almacenamiento de objetos para respaldos ----------------
resource "azurerm_storage_account" "respaldos" {
  name                            = "${var.prefijo}respaldos"
  resource_group_name             = azurerm_resource_group.nexo.name
  location                        = azurerm_resource_group.nexo.location
  account_tier                    = "Standard"
  account_replication_type        = "LRS"
  min_tls_version                 = "TLS1_2"
  allow_nested_items_to_be_public = false
  shared_access_key_enabled       = true
  tags                            = local.etiquetas
}

resource "azurerm_storage_container" "respaldos" {
  name                  = local.contenedor
  storage_account_id    = azurerm_storage_account.respaldos.id
  container_access_type = "private"
}

# Retención: los respaldos con más de 30 días se borran solos (control de costo)
resource "azurerm_storage_management_policy" "retencion" {
  storage_account_id = azurerm_storage_account.respaldos.id
  rule {
    name    = "borrar-30-dias"
    enabled = true
    filters {
      blob_types   = ["blockBlob"]
      prefix_match = ["${local.contenedor}/trazabilidad-"]
    }
    actions {
      base_blob {
        delete_after_days_since_modification_greater_than = 30
      }
    }
  }
}

# ---------------- VM del portal ----------------
resource "azurerm_linux_virtual_machine" "portal" {
  name                            = "vm-${local.nombre}"
  computer_name                   = "nube-portal01"
  resource_group_name             = azurerm_resource_group.nexo.name
  location                        = azurerm_resource_group.nexo.location
  size                            = var.tamano_vm
  admin_username                  = "nexoadmin"
  disable_password_authentication = true
  network_interface_ids           = [azurerm_network_interface.portal.id]
  tags                            = local.etiquetas

  admin_ssh_key {
    username   = "nexoadmin"
    public_key = var.llave_ssh_publica
  }

  identity {
    type = "SystemAssigned"
  }

  os_disk {
    caching              = "ReadWrite"
    storage_account_type = "Standard_LRS"
    disk_size_gb         = 30
  }

  source_image_reference {
    publisher = "Canonical"
    offer     = "ubuntu-24_04-lts"
    sku       = "server"
    version   = "latest"
  }

  custom_data = base64encode(templatefile("${path.module}/cloud-init.yaml.tftpl", {
    wg_ip_nube            = var.wg_ip_nube
    wg_ip_lab             = var.wg_ip_lab
    lab_red               = var.lab_red
    wg_privada_nube       = wireguard_asymmetric_key.nube.private_key
    wg_publica_lab        = wireguard_asymmetric_key.lab.public_key
    portal_db_password    = var.portal_db_password
    respaldo_db_password  = var.respaldo_db_password
    flask_secret          = var.flask_secret
    kc_cliente_portal     = var.kc_cliente_portal
    oidc_issuer           = "http://${var.ip_sso}:8080/realms/sierraverde"
    ip_monitoreo          = var.ip_monitoreo
    cuenta_almacenamiento = azurerm_storage_account.respaldos.name
    contenedor            = local.contenedor
    app_py                = filebase64("${local.portal_dir}/app.py")
    requirements          = filebase64("${local.portal_dir}/requirements.txt")
    dockerfile            = filebase64("${local.portal_dir}/Dockerfile")
    compose               = filebase64("${local.portal_dir}/despliegue/compose.yml")
    caddyfile             = base64encode(templatefile("${local.portal_dir}/despliegue/Caddyfile.tftpl", { fqdn = local.fqdn, acme_email = var.acme_email }))
    arrancar              = filebase64("${local.portal_dir}/despliegue/arrancar.sh")
    respaldo              = filebase64("${local.portal_dir}/despliegue/respaldo-blob.sh")
    restaurar             = filebase64("${local.portal_dir}/despliegue/restaurar-blob.sh")
  }))
}

# La VM escribe/lee respaldos con su identidad administrada (sin llaves en el código ni en la VM)
resource "azurerm_role_assignment" "vm_blob" {
  scope                = azurerm_storage_account.respaldos.id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = azurerm_linux_virtual_machine.portal.identity[0].principal_id
}

# Apagado automático diario (control de gasto) — 23:00 hora del centro de México
resource "azurerm_dev_test_global_vm_shutdown_schedule" "portal" {
  virtual_machine_id    = azurerm_linux_virtual_machine.portal.id
  location              = azurerm_resource_group.nexo.location
  enabled               = true
  daily_recurrence_time = "2300"
  timezone              = "Central Standard Time (Mexico)"
  tags                  = local.etiquetas
  notification_settings {
    enabled = false
  }
}

# ---------------- Archivos para el laboratorio (en .secrets, no versionados) ----------------
resource "local_sensitive_file" "wg_lab" {
  filename = "${var.ruta_secretos}/wg-lab.json"
  content = jsonencode({
    ip_lab             = var.wg_ip_lab
    llave_privada_lab  = wireguard_asymmetric_key.lab.private_key
    llave_publica_nube = wireguard_asymmetric_key.nube.public_key
    endpoint           = "${azurerm_public_ip.portal.ip_address}:51820"
  })
}

resource "local_file" "nube" {
  filename = "${var.ruta_secretos}/nube.json"
  content = jsonencode({
    url_portal            = local.url_portal
    fqdn                  = local.fqdn
    ip_publica            = azurerm_public_ip.portal.ip_address
    cuenta_almacenamiento = azurerm_storage_account.respaldos.name
  })
}
