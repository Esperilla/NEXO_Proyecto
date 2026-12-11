# Runbook de recuperación — NEXO como Código

**Regla:** nada se configura a mano en los servidores. Toda recuperación se hace con `nexo.ps1`, que
vuelve a aplicar el código. Si en algún momento hace falta intervenir a mano, se declara en voz alta y
se anota en la tabla del final.

Los tiempos se miden solos y quedan en `logs/tiempos.log`. El RTO medido proviene de los ensayos de la semana 3
(2026-12-02 a 2026-12-09) y se cuenta desde que se provoca la falla hasta que el servicio vuelve a estar
disponible y verificado.

## Resumen de RTO

| Componente | Detección | Comando de recuperación | RTO objetivo | RTO medido |
|---|---|---|---|---|
| VM completa de una sede Linux | Zabbix: host "no disponible" en el tablero (si es Coatepec **no llega correo**: el servidor de correo es esa VM) | `.\nexo.ps1 reconstruir <vm>` | 15 min | **20 min 14 s** (`coa-srv01`, 2026-12-09: detección en el tablero 2:27; incluye diagnosticar y corregir el montaje colgado del NAS en Huatusco, ver sección 1). Validación completa en verde a los 22:26 |
| VM Windows (Córdoba) | Zabbix: host "no disponible" | `.\nexo.ps1 reconstruir cor-win01` | 25 min | **15 min 14 s** (2026-12-09, VM destruida con `vagrant destroy`: detección en el tablero 2:30, `reconstruir` 14:50, disponible en Zabbix 15:14; unidad Z: verificada con `validar`) |
| Contenedor de Keycloak (IdP) | Zabbix: "Keycloak SSO detenido en xal-dc01" + correo | `.\nexo.ps1 configurar` | 5 min | **5 min 40 s** (2026-12-09, contenedor eliminado con `docker rm -f`: correo 0:40, `configurar` 5:23, SSO verificado en portal y Zabbix 5:40) |
| Despliegue en la nube del portal | Zabbix: "Portal… detenido" / nube-portal01 no disponible | `.\nexo.ps1 reconstruir nube` | 15 min | **7 min 19 s** y **6 min 19 s** (2 ensayos, 2026-12-02; datos restaurados desde Blob con el lote marcador) |
| Un disco del RAID5 | Zabbix: "RAID5 degradado en coa-srv01" (DISASTER) + correo | Procedimiento RAID (abajo) | 10 min | **1 min 13 s** (2026-12-09: `/dev/sdc` marcado como fallado y retirado; correo 0:38; `--re-add` no aplicó y se usó `--add`; arreglo `[UUU]` a 1:13) |
| Deriva de DNS o correo | Zabbix: "Registro DKIM/SPF/DMARC… no responde" o "Zona DNS… no responde" + correo; `.\nexo.ps1 validar` falla en DNS/DKIM | `.\nexo.ps1 configurar` | 5 min | **13 min 53 s** (simulacro 2026-12-04: zona corrupta; detección ~10 min solo con `validar` + recuperación 4:02). Tras agregar la consulta DNS a Zabbix: detección por correo 3:21 + recuperación 3:46 ≈ **7 min** (ventana reducida después a 90 s) |
| Todo (desastre total) | — | `.\nexo.ps1 down` y luego `.\nexo.ps1 up` | 60 min down **3:19** + up **37:52** (corrida grabada en video el 2026-12-02, sin intervención; ensayo previo: 3:44 + ~40 min) |

---

## 1. VM completa de una sede (xal-dc01, coa-srv01, hua-mon01, cor-win01)

**Detectar.** En Zabbix (*Monitoring → Hosts*) el host aparece "no disponible" y llega un correo a `soporte@`. Para confirmar: `.\nexo.ps1 estado`.

**Reconstruir.**
```powershell
.\nexo.ps1 reconstruir coa-srv01
```
El comando hace `vagrant destroy` y `vagrant up` de esa VM, instala la llave del laboratorio y ejecuta `site.yml`, que solo cambia lo que falta.

**Qué pasa con los datos.**
- `xal-dc01`: el directorio LDAP se vuelve a sembrar desde el código (OUs y usuarios). La llave del realm se regenera y Ansible redistribuye el certificado a Zabbix en la misma corrida.
- `coa-srv01`: se crea un RAID nuevo y vacío. Los respaldos del portal se recuperan en la siguiente corrida de `nexo-respaldo-portal`, y Blob conserva la copia principal. Los buzones se recrean vacíos.
- `hua-mon01`: Zabbix arranca vacío y los agentes se **autorregistran solos** en 1–2 minutos.
- `cor-win01`: el agente y el mapeo Z: se reinstalan.

**Verificar:** `.\nexo.ps1 validar` y el tablero de Zabbix en verde.

> Ensayo del 2026-12-09 (`coa-srv01`): la reconstrucción reveló que los montajes del NAS en `hua-mon01`
> quedaban colgados y `site.yml` fallaba con "File exists". El rol `cliente_nas` ahora los libera solo
> (`umount -l` si no responden).

## 2. Contenedor del proveedor de identidad (Keycloak)

**Detectar.** El disparador "Keycloak SSO detenido en xal-dc01" envía un correo y el portal muestra un error al iniciar sesión. La consulta pública de lotes **sigue funcionando**.

**Reconstruir.**
```powershell
.\nexo.ps1 configurar
```
Keycloak es inmutable: el rol recrea el contenedor, este importa el realm desde Git, federa los usuarios desde LDAP y conserva la llave de firma de `/opt/nexo/keycloak`. **Ni el portal ni Zabbix se reconfiguran.**

**Verificar:** iniciar sesión en el portal y en Zabbix con `auditor.prueba`.

## 3. Despliegue del portal en la nube

**Detectar.** El disparador "Portal de trazabilidad HTTPS detenido" o el host `nube-portal01` "no disponible"; la URL pública no responde.

**Reconstruir.**
```powershell
.\nexo.ps1 reconstruir nube
```
OpenTofu compara el estado con Azure y recrea solo lo que falte (VM, NIC, IP…). En el primer arranque, cloud-init ejecuta `nexo-arrancar-portal`; como la BD está vacía, **restaura `ultimo.dump` desde Blob** antes de levantar la aplicación. Después, Ansible reconfigura el túnel en Xalapa si las llaves cambiaron.

Si alguien borró recursos desde la consola, primero: `tofu -chdir=tofu refresh`.

**Verificar:** abrir la URL pública, consultar `SV-2026-0001` y comprobar que el número de lotes en `/salud` coincida con el anterior al desastre.

**Ensayo recomendado antes de la defensa** (demuestra que los datos sí vienen del respaldo):
```powershell
vagrant ssh hua-mon01 -c "bash /vagrant/scripts/marcar-lote-simulacro.sh SV-SIMULACRO-02"
```
```powershell
.\nexo.ps1 reconstruir nube
```
Después de reconstruir, `https://<portal>/consulta?codigo=SV-SIMULACRO-02` debe mostrar el lote.
Para revisar la VM por dentro (agente, contenedores, respaldos), usa `scripts/diagnostico-nube.sh`.

## 4. Un disco del arreglo RAID5

**Detectar.** El disparador "RAID5 degradado en coa-srv01" (severidad DISASTER) envía un correo. Para confirmar:
```powershell
vagrant ssh coa-srv01 -c "cat /proc/mdstat; sudo mdadm --detail /dev/md0"
```
**Reconstruir** (si el disco "falló" de forma lógica en el simulacro):
```powershell
vagrant ssh coa-srv01 -c "sudo mdadm /dev/md0 --remove failed; sudo mdadm /dev/md0 --re-add /dev/sdX || sudo mdadm /dev/md0 --add /dev/sdX"
```
Sustituir `sdX` por el disco que `mdadm --detail` muestre como `removed`/`faulty`. Si el disco virtual se eliminó físicamente, `vagrant reload coa-srv01` lo vuelve a crear vacío y se ejecuta `--add`.

**Verificar:** `watch cat /proc/mdstat` hasta `[UUU]`; el disparador se resuelve y llega el correo de "RESUELTO".

> Este es el único procedimiento con un comando de operación en el servidor (`mdadm --add`). Si se
> exige cero intervención, se declara como deuda técnica.

## 5. Deriva de configuración (DNS o correo)

**Detectar.** Zabbix consulta la zona de Xalapa cada 30 s (`net.dns.record`: SOA, SPF, DKIM y DMARC) y envía un
correo si un registro falta o la zona no carga. Para confirmar: `.\nexo.ps1 validar` falla en "SPF, DMARC y DKIM
publicados" o en "Verificar la firma DKIM".

> Lección del simulacro del 2026-12-04: vigilar solo el puerto 53 no basta, porque BIND puede seguir escuchando con
> la zona rota. Por eso se monitorea el **contenido** de las respuestas, no solo que el servicio esté vivo.

**Reconstruir.**
```powershell
.\nexo.ps1 configurar
```
La zona DNS y los archivos de docker-mailserver son plantillas: Ansible los reescribe, recarga BIND o reinicia el correo, y no toca nada más.

---

## Registro de intervenciones manuales (deuda técnica)

| Fecha | Componente | Intervención | Por qué no estaba automatizada | Acción correctiva |
|---|---|---|---|---|
| | | | | |
