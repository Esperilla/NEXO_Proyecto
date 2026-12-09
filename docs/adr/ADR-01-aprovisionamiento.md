# ADR-01 · Capa de aprovisionamiento

**Estado:** aceptado · **Responsable:** Jorge Gael Hernández Marcial · **Fecha:** 2026-12-07

## Contexto
Hay que crear desde código cuatro VM locales (3 Debian 13 y 1 Windows Server 2025) en un anfitrión
Windows 11 Home con 16 GB de RAM, además de la red, la VM y el almacenamiento en Azure.

## Opciones consideradas
1. **Vagrant (laboratorio) + OpenTofu (nube)**
2. Terraform/OpenTofu para todo (proveedor de VMware Workstation)
3. Pulumi (Python) para todo
4. Scripts de PowerShell con `vmrun` + Azure CLI

## Criterios de comparación
| Criterio | Vagrant + OpenTofu | OpenTofu para todo | Pulumi | Scripts |
|---|---|---|---|---|
| Declarativo | Sí / Sí | Sí | Sí, en código imperativo | No |
| Soporte maduro de VMware Workstation | Sí (plugin oficial) | Proveedor comunitario poco mantenido | No | Parcial |
| Boxes listas Debian 13 / WS2025 | Sí | No (hay que hacer plantillas con Packer) | No | No |
| Estado | `.vagrant/` y `terraform.tfstate` locales | tfstate | Pulumi Cloud o archivo | Ninguno |
| Licencia | MPL-2.0 (Vagrant BSL, uso educativo permitido) | MPL-2.0 | Apache-2.0 | — |
| Experiencia previa | Sí (práctica de Unidad 8) | No | No | Parcial |

## Decisión
**Vagrant** para el laboratorio y **OpenTofu** (fork abierto de Terraform) para Azure. Las VM se leen
de `ansible/inventory/hosts.yml`, así existe una sola fuente de verdad para IP y recursos.

- **¿Declarativo o imperativo?** Los dos son declarativos: el `Vagrantfile` describe máquinas y el HCL describe recursos.
- **¿Dónde vive el estado?** Localmente (`.vagrant/`, `tofu/terraform.tfstate`), ignorado por Git porque contiene secretos. Con un solo operador no se justifica un backend remoto. Si el equipo creciera, se usaría un backend `azurerm` con bloqueo.
- **¿Sirve para laboratorio y nube?** Ninguna herramienta resolvía bien ambos lados. Se aceptan dos herramientas, ambas invocadas por el mismo punto de entrada `nexo.ps1`.

## Consecuencias aceptadas
- Dos sintaxis (Ruby/HCL) en lugar de una.
- Si se pierde `terraform.tfstate`, OpenTofu "olvida" la nube. Mitigación: todo vive en un solo grupo de recursos que puede borrarse con `az group delete`.
- Dependencia de VMware Workstation. El `Vagrantfile` podría portarse a VirtualBox cambiando solo el bloque `provider`.

## Fuentes
- developer.hashicorp.com/vagrant/docs/providers/vmware · opentofu.org/docs · registry.terraform.io/providers/hashicorp/azurerm
