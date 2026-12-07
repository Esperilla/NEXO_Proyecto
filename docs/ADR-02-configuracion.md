# ADR-02 · Capa de configuración

**Estado:** aceptado · **Responsable:** Alexis Esperilla · **Fecha:** 2026-12-01 · **Actualizado:** 2026-12-04 (rotación de secretos y deuda técnica)

## Contexto
Hay que configurar Linux (DNS, LDAP, correo, RAID, NAS, Zabbix) y Windows (agente, rutas, NAS) de
forma idempotente y sin dejar secretos en el repositorio.

## Opciones consideradas
1. **Ansible** (sin agente, SSH/WinRM)
2. Salt (maestro + minions)
3. Puppet (agente + servidor)
4. cloud-init solamente + DSC de PowerShell para Windows

## Criterios de comparación
| Criterio | Ansible | Salt | Puppet | cloud-init + DSC |
|---|---|---|---|---|
| Linux y Windows con una herramienta | Sí (SSH y WinRM) | Sí | Sí | No (dos herramientas) |
| Infraestructura extra | Ninguna (sin agente) | Maestro | Servidor Puppet | Ninguna |
| Idempotencia | Módulos declarativos (`state: present`) | Sí | Sí | cloud-init solo corre al primer arranque |
| Módulos para Zabbix/Keycloak/LDAP/Docker | Sí (community.*) | Limitados | Limitados | No |
| Curva de aprendizaje | Baja (YAML; ya usado en U8) | Media | Alta | Media |

## Decisión
**Ansible**, ejecutado desde `hua-mon01` como controlador porque Ansible no corre de forma nativa en
Windows y WSL no está disponible en el anfitrión. **cloud-init** se usa solo para el primer arranque de
la VM de Azure, porque esa VM no tiene SSH expuesto.

- **¿Cómo configura Windows y Linux?** Linux por SSH con una llave generada en `.secrets/`; Windows por WinRM (NTLM) con los módulos `ansible.windows` y `community.windows`.
- **¿Cómo garantiza idempotencia?** Con módulos declarativos, comandos con `creates:` o `changed_when`, valores con sal estable (hash de contraseñas) y seriales DNS derivados del contenido. Se comprueba con `.\nexo.ps1 idempotencia`, que falla si `changed>0`.
- **¿Cómo maneja secretos?** `nexo.ps1` genera contraseñas aleatorias en `.secrets/secrets.yml`, fuera de Git. Ansible lo carga con `vars_files`; las tareas sensibles llevan `no_log`. En los servidores los secretos quedan en archivos `.env` con modo 600. Para rotarlos se borra `.secrets/` y se reconstruye con `.\nexo.ps1 down` + `.\nexo.ps1 up` (~41 min medidos): algunos servicios (administrador de LDAP y de Keycloak) solo toman su contraseña al crearse, así que un simple `configurar` no basta.

## Consecuencias aceptadas
- El controlador vive dentro del laboratorio: si se destruye `hua-mon01`, `vagrant up` lo recrea y vuelve a instalar Ansible.
- Se optó por no usar Ansible Vault: los secretos nunca entran al repositorio, así que no hace falta cifrarlos dentro de él.

## Deuda técnica identificada (seguridad de los secretos en el equipo del operador)
- **El repositorio está dentro de una carpeta de OneDrive.** Aunque `.secrets/`, `.env` y el estado de OpenTofu
  están fuera de Git, OneDrive los **sincroniza a la nube de Microsoft**: no es una fuga pública, pero sí una
  copia fuera del control del operador.
- **El estado de OpenTofu (`tofu/terraform.tfstate`) contiene secretos:** las llaves de WireGuard y las
  contraseñas que se pasan a la VM de Azure. También está en `.gitignore`.
- **Mejora propuesta:** mover el repositorio fuera de OneDrive (por ejemplo `C:\nexo`) o excluir esas carpetas
  de la sincronización; en un equipo de varias personas, cifrar `secrets.yml` con Ansible Vault y guardar el
  estado de OpenTofu en un backend remoto con acceso restringido (`azurerm` con bloqueo).

## Fuentes
- docs.ansible.com (windows_winrm, community.zabbix, community.general.ldap_entry) · cloudinit.readthedocs.io
