variable "region" {
  description = "Región de Azure (Azure for Students limita algunas regiones)"
  type        = string
  default     = "northcentralus"
}

variable "tamano_vm" {
  description = "Tamaño de la VM del portal"
  type        = string
  default     = "Standard_B2ats_v2"
}

variable "prefijo" {
  description = "Prefijo único global (DNS del portal y cuenta de almacenamiento). Solo minúsculas y números."
  type        = string
  validation {
    condition     = can(regex("^[a-z0-9]{3,12}$", var.prefijo))
    error_message = "El prefijo debe tener de 3 a 12 caracteres en minúsculas o números."
  }
}

variable "acme_email" {
  description = "Correo opcional para avisos de Let's Encrypt"
  type        = string
  default     = ""
}

variable "ip_publica_lab" {
  description = "IP pública desde la que sale el laboratorio; solo ella puede abrir el túnel WireGuard"
  type        = string
}

variable "llave_ssh_publica" {
  description = "Llave pública SSH del laboratorio (la privada nunca sale de .secrets)"
  type        = string
}

variable "ruta_secretos" {
  description = "Carpeta local .secrets donde se escriben los parámetros del túnel para Ansible"
  type        = string
}

# --- Secretos: llegan como TF_VAR_* desde .secrets/secrets.yml, nunca desde el repositorio ---
variable "portal_db_password" {
  type      = string
  sensitive = true
}
variable "respaldo_db_password" {
  type      = string
  sensitive = true
}
variable "kc_cliente_portal" {
  type      = string
  sensitive = true
}
variable "flask_secret" {
  type      = string
  sensitive = true
}

# --- Red (coincide con ansible/inventory/hosts.yml) ---
variable "red_nube" {
  type    = string
  default = "10.10.100.0/24"
}
variable "lab_red" {
  type    = string
  default = "10.10.128.0/18"
}
variable "wg_ip_nube" {
  type    = string
  default = "10.10.200.1"
}
variable "wg_ip_lab" {
  type    = string
  default = "10.10.200.2"
}
variable "ip_sso" {
  type    = string
  default = "10.10.130.10"
}
variable "ip_monitoreo" {
  type    = string
  default = "10.10.150.10"
}
