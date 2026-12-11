# Declaración de uso de fuentes e inteligencia artificial

**Proyecto:** NEXO como Código · Declaración de uso de fuentes e inteligencia artificial

## Herramienta de IA utilizada

- **Claude (Anthropic), mediante Claude Code**, como asistente de programación y documentación.

## Qué partes se generaron con asistencia de IA

| Componente | Archivos | Participación de la IA | Cómo se verificó |
|---|---|---|---|
| Estructura del repositorio y punto de entrada | `nexo.ps1`, `Vagrantfile`, `scripts/` | Borrador inicial generado por IA a partir del diseño acordado | Ejecución completa `up`/`down` y lectura línea por línea |
| Roles de Ansible | `ansible/roles/*` | Borrador inicial generado por IA | Ejecución, prueba de idempotencia (`changed=0`), `validar.yml` || Nube (OpenTofu + cloud-init) | `tofu/*` | Borrador inicial generado por IA | `tofu validate`, `tofu plan`, despliegue real y destrucción |
| Portal de trazabilidad | `portal/*` | Borrador inicial generado por IA | Pruebas manuales de SSO, consulta pública y prueba de carga |

La bitácora siguiente registra cada problema encontrado al ejecutar y probar el código generado (error →
causa → corrección), incluidas las hipótesis que resultaron equivocadas. Es la evidencia de que nada se
integró sin verificarlo.

## Bitácora de verificación y correcciones

| Fecha | Componente | Problema encontrado | Corrección |
|---|---|---|---|
| 2026-12-01 | Red del laboratorio | `vagrant up`: la IP 10.10.10.10 chocaba con vmnet2 (10.10.10.0/24) y la NAT vmnet8 usa 10.10.20.0/24, ambas de prácticas anteriores | Laboratorio movido a 10.10.128.0/18 (sedes .130/.140/.150/.160) |
| 2026-12-01 | Red del laboratorio | Vagrant VMware Utility no puede crear vmnets nuevas en VMware 26H1 ("Failed to create new device") | vmnet3 host-only 10.10.128.0/18 creada una vez en el Editor de red virtual; Vagrant la reutiliza |
| 2026-12-01 | Discos del RAID | `config.vm.disk` (experimental) truena en vagrant-vmware-desktop 3.0.5 (`disk.rb:129`, filename nil) | Discos creados con `vmware-vdiskmanager` en un trigger y conectados por `.vmx` a SATA 2–4 |
| 2026-12-01 | Llave SSH del laboratorio | `ssh-keygen -N '""'` en PowerShell 7 creó la llave CON la frase `""`; Ansible quedaba "UNREACHABLE" | Generación con `Start-Process` (línea literal `-N ""`), verificada con `ssh-keygen -y -P ""` |
| 2026-12-01 | Plantillas Zabbix | `configuration.import` rechazó los UUID: Zabbix 7 exige UUIDv4 y `to_uuid` genera v5 | Macro `uuid4()` determinista (md5 con bits de versión 4) |
| 2026-12-01 | Tipo de medio Zabbix | `message_format: text` no es válido | Cambiado a `plaintext` |
| 2026-12-01 | Correo DKIM | Mensajes sin `DKIM-Signature`: docker-mailserver omite su configuración al *reiniciar* el contenedor y nunca cargó la llave | El handler ahora *recrea* el contenedor; verificado con `nexo-verificar-dkim` (DKIM VALIDO) |
| 2026-12-01 | Red Windows | Vagrant dejó la 2.ª tarjeta en 169.254.x.x (no aplica IP fija con VMware en Windows) | Aprovisionador PowerShell `red-windows` idempotente |
| 2026-12-01 | WinRM | "Read timed out (30 s)" al descargar/instalar el MSI de Zabbix | `ansible_winrm_read_timeout_sec: 150` |
| 2026-12-01 | NAS en Windows | `New-SmbGlobalMapping` por WinRM falla ("logon session does not exist", 0xC000005F), incluso con become SYSTEM; además el usuario sin dominio | Tarea programada como SYSTEM al arranque + usuario `SIERRAVERDE\u-calidad` |
| 2026-12-01 | Idempotencia | 2.ª ejecución con cambios en la importación de plantillas Zabbix (siempre "changed") y en el mapeo del NAS | Importar solo si cambió la definición; verificar mapeo antes de recrear. Resultado: `changed=0` en los 4 nodos |
| 2026-12-01 | Región de Azure | 403 `RequestDisallowedByAzure`: Azure for Students solo permite 5 regiones (South Central US no) | Región `northcentralus` (consultada con `az policy assignment list`) |
| 2026-12-01 | Tamaño de VM en Azure | 409 `SkuNotAvailable` para Standard_B1ms en North Central US | `Standard_B2ats_v2` (más barata) + 2 GB de swap en cloud-init |
| 2026-12-01 | RAM del anfitrión | Solo 0.7 GB libres con las VM a 9.7 GB: VMware paginaba a disco | RAM medida por VM y reducida a 6.25 GB en total; Keycloak limitado a 768 MB |
| 2026-12-01 | Reinicio de VM Linux | `vagrant reload` reconfigura la red de Debian, corta SSH y no monta `/vagrant` | `auto_config: false` + aprovisionador `red-linux` idempotente |
| 2026-12-02 | Rutas hacia la nube | Tras un `ifdown/ifup` de eth1 se borraban las rutas; el servicio seguía "active" y Ansible no lo detectaba; el respaldo al NAS fallaba | Script en `/etc/network/if-up.d/` + tarea que detecta rutas faltantes y las repone |
| 2026-12-02 | Zona DNS | Si el rol de correo no corría, la zona se regeneraba SIN el registro DKIM (dependencia de orden no declarada) | El rol DNS lee la llave directamente de coa-srv01 y se niega a publicar una zona sin DKIM |
| 2026-12-02 | Agente Zabbix en Azure | Agente inactivo. Primera hipótesis (ruta del log) era incorrecta; el diagnóstico real (`apt-cache policy`) mostró que `zabbix-agent` **no existe en Ubuntu 24.04** y cloud-init falló al instalarlo | Agente 2 desde el repositorio oficial de Zabbix 7.0 (igual que en Windows). Dos reemplazos de la VM sirvieron como ensayo: el portal se restauró desde Blob con el lote marcador |
| 2026-12-02 | Portal (revisión del autor) | El portal mostraba "(sin sede)": Keycloak leía la OU de LDAP pero no la enviaba en el token | Mapper OIDC `sede` en el cliente del portal; verificado: sede='Xalapa' |
| 2026-12-02 | Zabbix SAML | La prueba automática de SSO falló con "Found an Attribute element with duplicated Name" (scope `role_list` de Keycloak repite `Role`) | Cliente SAML `zabbix` sin scopes por defecto; `probar-sso.py` confirma SSO real (Zabbix sin volver a pedir contraseña) |
| 2026-12-02 | Tablero Zabbix (revisión del autor) | "Host availability" mostraba 5 "Unknown": el widget de fábrica solo cuenta agentes pasivos | Tablero "NEXO Sierra Verde" creado por API con disponibilidad de agentes activos |
| 2026-12-02 | Alertas de Windows | 5 problemas por servicios que Windows detiene por diseño y VMware Tools de la box que no arranca | Macro `{$SERVICE.NAME.NOT_MATCHES}` ampliada en cor-win01 (VMware Tools: deuda técnica documentada) |
| 2026-12-02 | Prueba de carga | k6 no podía escribir la salida (corre como uid 12345 en su imagen) | `docker run --user $(id -u):$(id -g)` |
| 2026-12-02 | Diseño de la prueba de carga | La rampa original (hasta 60 usuarios, 1 s de espera) solo generó ~20 pet/s: no encontraba el umbral | Rampa 10→200 usuarios con 0.5 s; el informe detecta la saturación (throughput plano + CPU 99.5 % en Zabbix) |
| 2026-12-02 | Ensayo `up` desde vacío | Se trabó 26 min en `cor-win01`: "Waiting for machine to reboot" tras `Setting hostname` (Vagrant no detecta el regreso de Windows; WinRM sí respondía) | Se quitó `m.vm.hostname`; el nombre lo pone Ansible (`win_hostname` + `win_reboot`) |
| 2026-12-02 | Validación tras `up` | "Todos disponibles en Zabbix" falló por tiempos: la validación corrió antes del primer latido de los agentes recién registrados | La tarea reintenta hasta 3 min |
| 2026-12-02 | Idempotencia tras `up` desde vacío | 2.ª corrida con cambios: (1) mdadm.conf, porque el RAID5 nuevo reporta `spares=1` mientras reconstruye paridad; (2) macro de Windows, aplicada antes de que Windows se autorregistrara | (1) Comparar solo por UUID; (2) esperar el autorregistro de Windows antes de aplicar su macro. Resultado: `changed=0` |
| 2026-12-02 | Seguridad del repositorio | La carpeta temporal `.secrets.respaldo/` (creada para el ensayo) no estaba en `.gitignore` | Borrada; `.gitignore` ahora cubre `.secrets*/` |
| 2026-12-02 | Sesión de Azure | Al grabar el video, `down` y `up` fallaron: la política del tenant exige renovar MFA (AADSTS50078) y `az account show` no lo detecta | Primera corrección insuficiente (revisaba el token de administración, que seguía vigente). Causa real: azurerm pide un token de **Microsoft Graph**, que es el que vence con el MFA. `nexo.ps1` ahora pide ese token (`--resource-type ms-graph`) antes de empezar y muestra el `az login --scope` exacto |
| 2026-12-04 | Correo (revisión del autor) | No había interfaz gráfica para leer los buzones; las alertas solo se veían por terminal o con un cliente IMAP | Webmail Roundcube en contenedor junto a docker-mailserver (`10.10.140.10:8081`), vigilado por Zabbix y con prueba de inicio de sesión en `validar.yml`. Sin SSO (decisión en ADR-03) |
| 2026-12-04 | Prueba de alerta | `probar-alerta.yml` aceptaba cualquier correo "RESUELTO" y dio por buena una alerta de Windows sin relación | El filtro exige que el asunto sea de Keycloak |
| 2026-12-04 | Simulacro de desastre (zona DNS corrupta) | BIND siguió activo con el puerto 53 abierto pero la zona no cargaba (SERVFAIL): Zabbix no alertó y la falla solo se detectó con `validar` (~10 min). RTO 13:53 contra 5 min objetivo | Ítems `net.dns.record` en la plantilla de Xalapa (SOA, SPF, DKIM, DMARC) con disparador por contenido o falta de datos. Prueba: al quitar el DKIM llegó el correo PROBLEMA en 3:21 (después se redujo la ventana a 90 s) y RESUELTO tras `configurar` |
| 2026-12-09 | Encendido del laboratorio tras apagarlo | El túnel WireGuard no levantó: al arrancar, `wg-quick` corría antes que Docker y su PostUp fallaba porque la cadena `DOCKER-USER` aún no existía; la validación falló en el respaldo por el túnel | Ajuste de systemd `After=docker.service` para `wg-quick@wg0` (rol `wireguard`); verificado reiniciando `xal-dc01`: el túnel levanta solo |
| 2026-12-09 | Medición de RTO (VM de Coatepec) | Tras `reconstruir coa-srv01`, `site.yml` falló en `hua-mon01`: los montajes CIFS del NAS anterior quedaban colgados ("File exists") | El rol `cliente_nas` libera con `umount -l` los montajes que no responden antes de montar; validación completa en verde |
| 2026-12-09 | Evidencia de costos y destrucción | Al revisar la suscripción apareció `NetworkWatcherRG`, que Azure crea solo al crear una red virtual: no está en el estado de OpenTofu y `down` no lo borraba. `down` tampoco dejaba evidencia escrita | `down` borra el Network Watcher de la región y su grupo si queda vacío, y genera `docs/evidencia/destruccion-*.md` comprobando grupo, etiquetas, estado de OpenTofu y VM (falla si queda algo). Costo real con `scripts/consultar-costos.ps1` (API de Cost Management): 1.03 USD |
| 2026-12-01 | Herramientas del anfitrión | WSL/Docker Desktop no arrancan (Hyper-V desactivado para VMware) | gitleaks y k6 se ejecutan en contenedores dentro de hua-mon01 |

## Fuentes consultadas y código de terceros reutilizado

| Fuente | Uso | Licencia |
|---|---|---|
| Reporte propio "Automatización de infraestructura con Vagrant, Ansible y Podman" (Unidad 8) | Patrón Vagrantfile + Ansible, solución al NAT de VMware (`ssh_info_public`) | Trabajo propio |
| Documentación de Vagrant VMware provider | Discos extra (`config.vm.disk`), `clone_directory` | MPL-2.0 / docs |
| Documentación de docker-mailserver | Variables de entorno, `setup config dkim` | MIT |
| Documentación de Keycloak 26 (import de realm, federación LDAP, SAML) | `realm.json.j2` | Apache-2.0 |
| Documentación de Zabbix 7.0 (API, autorregistro, SAML) y colección community.zabbix | Rol `zabbix` | AGPL-3.0 / GPL-3.0 |
| Documentación de OpenTofu y proveedor azurerm 4.x | `tofu/` | MPL-2.0 |
| Documentación de Azure IMDS / identidades administradas | Respaldo a Blob sin llaves | docs |
| Imágenes de contenedor: osixia/openldap, quay.io/keycloak, docker-mailserver, roundcube/roundcubemail, zabbix/*, postgres, caddy, python | Servicios | Licencias de cada proyecto |
