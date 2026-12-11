# NEXO como Código — Grupo Sierra Verde Agroindustrial

Infraestructura completa de Grupo Sierra Verde (4 sedes on-premise + portal de trazabilidad en Azure)
definida como código. **Un comando la construye desde cero y otro la destruye.**

```powershell
.\nexo.ps1 up      # construye todo: secretos -> nube -> VM -> configuración -> validación
.\nexo.ps1 down    # destruye todo (recursos de Azure y VM)
```

## 1. Qué se construye

| Plano | Nodo | Sede | Servicios |
|---|---|---|---|
| VM Debian 13 | `xal-dc01` 10.10.130.10 | Xalapa | DNS BIND (SPF/DKIM/DMARC), OpenLDAP (OU por sede) 🐳, Keycloak SSO 🐳, gateway WireGuard |
| VM Debian 13 | `coa-srv01` 10.10.140.10 | Coatepec | Correo docker-mailserver 🐳 + webmail Roundcube 🐳, RAID5 mdadm (3 discos), NAS Samba por área, respaldos |
| VM Debian 13 | `hua-mon01` 10.10.150.10 | Huatusco | Zabbix 7.0 🐳 (servidor, web, BD), controlador Ansible, cliente Linux del NAS |
| VM Windows Server 2025 | `cor-win01` 10.10.160.10 | Córdoba | Agente Zabbix 2, cliente Windows del NAS (Z:) |
| Azure | `nube-portal01` 10.10.100.4 / 10.10.200.1 | Nube | Portal de trazabilidad 🐳 + PostgreSQL 🐳 + Caddy HTTPS 🐳, respaldo a Blob |

🐳 = contenedor. Diagrama y plan de direccionamiento: [docs/arquitectura.md](docs/arquitectura.md).

## 2. Requisitos del equipo anfitrión

| Requisito | Versión probada | Instalación |
|---|---|---|
| Windows 10/11, 16 GB RAM, 60 GB libres | Windows 11, 16 GB | — |
| VMware Workstation Pro | 26H1 | vmware.com (gratuito para uso personal) |
| Vagrant + plugin VMware | 2.4.9 / vagrant-vmware-desktop 3.0.5 | `winget install Hashicorp.Vagrant` · `vagrant plugin install vagrant-vmware-desktop` + Vagrant VMware Utility |
| OpenTofu | 1.13 | `winget install OpenTofu.Tofu` |
| Azure CLI | 2.x | `winget install Microsoft.AzureCLI` y luego `az login` (ver 2.2) |
| Cuenta Azure for Students | — | azure.microsoft.com/free/students |

No se necesitan Ansible, Docker Desktop ni WSL en Windows: Ansible corre dentro de `hua-mon01`, que actúa
como controlador, y gitleaks y k6 corren en contenedores dentro de esa misma VM.

### 2.1 Preparación única del anfitrión (VMware)

1. **Hyper-V y la Plataforma de máquina virtual deben estar desactivados** (Características de Windows).
   Con Hyper-V activo, VMware corre encima de él: más lento y con fallas de red en el NAT.
2. **Crear la red del laboratorio `vmnet3`.** Con VMware Workstation 26H1, la Vagrant VMware Utility no puede
   crear redes nuevas ("Failed to create new device"), pero sí reutiliza una existente. Una sola vez:
   1. Abre **Virtual Network Editor** (como administrador) → **Change Settings**.
   2. **Add Network…** → `VMnet3`.
   3. Tipo **Host-only**; Subnet IP `10.10.128.0`; Subnet mask `255.255.192.0`.
   4. **Desmarca** "Use local DHCP service…" y aplica.

   Comprobación (debe mostrar `10.10.128.1` con prefijo 18):
   ```powershell
   Get-NetIPAddress -InterfaceAlias "VMware Network Adapter VMnet3" -AddressFamily IPv4
   ```
   Se usa `10.10.128.0/18` para no chocar con redes de prácticas anteriores; si tu equipo ya usa ese
   rango, cambia las IP en `ansible/inventory/hosts.yml` y `tofu/variables.tf`.

### 2.2 Sesión de Azure (y renovación del MFA)

```powershell
az login --tenant <id-del-tenant> --scope "https://graph.microsoft.com/.default"
```
```powershell
az account set --subscription "Azure for Students"
```

- **El tenant universitario exige renovar el MFA periódicamente.** El proveedor de Azure de OpenTofu
  necesita un token de **Microsoft Graph**, y ese es el que vence (error `AADSTS50078`). `nexo.ps1`
  lo comprueba antes de empezar y, si venció, se detiene mostrando el `az login` exacto a ejecutar.
- Para comprobarlo antes de una corrida larga (debe mostrar una fecha):
  ```powershell
  az account get-access-token --resource-type ms-graph --query expiresOn -o tsv
  ```
- **Regiones permitidas:** Azure for Students solo permite desplegar en `westus`, `northcentralus`,
  `brazilsouth`, `chilecentral` y `belgiumcentral`. Para ver las de tu suscripción:
  `az policy assignment list --query "[].parameters"`.
- **Límite de certificados HTTPS:** Let's Encrypt emite como máximo 5 certificados por semana para el mismo
  nombre. Si vas a reconstruir la nube muchas veces en pocos días, cambia `NEXO_PREFIJO` en `.env`.

## 3. Variables a definir

1. `Copy-Item .env.example .env` y ajusta:
   - `NEXO_PREFIJO`: nombre único (minúsculas/números) → `https://<prefijo>-portal.<region>.cloudapp.azure.com`
   - `NEXO_AZ_REGION`, `NEXO_AZ_VM_SIZE`, `NEXO_ACME_EMAIL`, `NEXO_VM_DIR` (carpeta de discos de VM, fuera de OneDrive)
2. **Contraseñas: no se definen a mano.** `nexo.ps1` las genera aleatoriamente la primera vez en
   `.secrets/secrets.yml` junto con la llave SSH del laboratorio. `.secrets/` y `.env` están en `.gitignore`.

## 4. Comandos

| Comando | Qué hace | Tiempo esperado* |
|---|---|---|
| `.\nexo.ps1 up` | Construcción completa desde vacío | **37 min 52 s** medidos en la corrida grabada (nube 3:33 · VM 10:14 · Ansible 20:27 · validación 3:36), con las boxes ya descargadas; la primera descarga de boxes suma ~30–60 min según la red |
| `.\nexo.ps1 down` | Destrucción completa (nube + VM) y evidencia en `docs/evidencia/` | **3 min 19 s** medidos |
| `.\nexo.ps1 configurar` | Reaplica Ansible (corrige deriva de configuración) | ~4 min |
| `.\nexo.ps1 idempotencia` | Segunda ejecución; falla si `changed>0` | **3 min 30 s** medidos |
| `.\nexo.ps1 reconstruir <vm\|nube>` | Recupera un componente (simulacro) | ver [runbook](docs/runbook.md) |
| `.\nexo.ps1 validar` | Evidencias: SSO, DKIM, RAID, NAS, respaldo restaurado, Zabbix | ~3 min |
| `.\nexo.ps1 carga` | Prueba de carga k6 contra el portal | ~6 min |
| `.\nexo.ps1 secretos` | gitleaks sobre todo el historial de Git | <1 min |
| `.\nexo.ps1 estado` | Estado de VM y salidas de OpenTofu | — |

\* Los tiempos reales medidos se registran en `logs/tiempos.log` y se resumen en el [runbook](docs/runbook.md).

### Evidencias adicionales (se ejecutan desde el controlador `hua-mon01`)

| Comando | Evidencia |
|---|---|
| `vagrant ssh hua-mon01 -c "python3 /vagrant/scripts/probar-sso.py"` | U5: el mismo usuario entra al portal (OIDC) y a Zabbix (SAML) con un solo inicio de sesión |
| `vagrant ssh hua-mon01 -c "bash /vagrant/scripts/ejecutar-ansible.sh probar-alerta.yml"` | U1: detiene Keycloak, llega la alerta PROBLEMA a `soporte@`, lo recupera y llega RESUELTO |
| `vagrant ssh hua-mon01 -c "python3 /vagrant/scripts/informe-rendimiento.py"` | U2: genera `docs/rendimiento.md` con gráficas a partir de la última prueba de carga y de Zabbix |
| `vagrant ssh hua-mon01 -c "bash /vagrant/scripts/ejecutar-ansible.sh asbuilt.yml"` | Ficha técnica [as-built](docs/asbuilt.md) generada desde los nodos reales |
| `vagrant ssh hua-mon01 -c "bash /vagrant/scripts/diagnostico-nube.sh detalle"` | Estado interno de la VM de Azure (por el túnel; no tiene SSH público) |

## Documentación

[Arquitectura](docs/arquitectura.md) · [ADR](docs/adr/) · [As-built](docs/asbuilt.md) · [Runbook](docs/runbook.md) ·
[Rendimiento](docs/rendimiento.md) · [Costos y destrucción](docs/costos-y-destruccion.md) ·
[Declaración de fuentes e IA](docs/declaracion-ia.md)

## 5. Accesos tras `up`

| Servicio | URL | Usuario |
|---|---|---|
| Portal de trazabilidad | salida `url_portal` de `.\nexo.ps1 estado` | SSO: `auditor.prueba` |
| Zabbix | http://10.10.150.10:8080 | SSO (botón *Sign in with Single Sign-On*): `auditor.prueba` · local: `Admin` |
| Keycloak | http://10.10.130.10:8080 | `admin` |
| Webmail (Roundcube) | http://10.10.140.10:8081 | buzón sin dominio: `soporte` (alertas de Zabbix), `auditor.prueba`, `rsolis`… · contraseña `secreto_buzones` |
| NAS | `\\10.10.140.10\<area>` | `u-<area>` |

Las contraseñas están en `.secrets/secrets.yml` (solo en la máquina del operador).

## 6. Estructura del repositorio

```
nexo.ps1                 punto de entrada único
Vagrantfile              VM del laboratorio (lee ansible/inventory/hosts.yml)
ansible/                 configuración de todos los nodos (site.yml) y evidencias (validar.yml)
tofu/                    nube pública (Azure) con OpenTofu + cloud-init
portal/                  aplicación de trazabilidad (Flask) y su despliegue en contenedores
loadtest/                prueba de carga (k6)
docs/                    arquitectura, ADR, as-built, runbook, rendimiento, costos, declaración de IA
```
