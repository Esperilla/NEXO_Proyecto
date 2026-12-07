# ADR-03 · Capa de contenedores

**Estado:** aceptado · **Responsable:** Camila Barrera · **Fecha:** 2026-12-01 · **Actualizado:** 2026-12-04 (webmail Roundcube)

## Contexto
Al menos tres servicios deben correr en contenedores. Hay poca RAM (unos 10 GB para todas las VM) y
cada servicio debe poder recuperarse rápido en el simulacro.

## Opciones consideradas
1. **Docker CE + Docker Compose v2** dentro de cada VM
2. Podman + systemd (usado en la práctica de U8)
3. k3s (Kubernetes ligero)
4. Servicio administrado de la nube (Azure Container Apps)

## Criterios de comparación
| Criterio | Docker + Compose | Podman | k3s | Container Apps |
|---|---|---|---|---|
| Consumo de RAM extra | Bajo | Muy bajo | ~500 MB por nodo | 0 local, con costo en nube |
| Imágenes oficiales (Keycloak, Zabbix, docker-mailserver) documentadas para | Compose | Compatible | Helm | Sí |
| Módulo Ansible idempotente | `docker_compose_v2` | `podman_container` | `k8s` | — |
| Red hacia el túnel WireGuard | Simple (puertos al host) | Simple | Compleja (CNI) | Requiere VNet integrada (costo) |
| Complejidad para un equipo de 1 persona | Baja | Baja | Alta | Media |

## Decisión
**Docker CE + Compose v2** en las VM y en la VM de Azure.

**Qué se contenedoriza y por qué**

| Contenedor | Motivo |
|---|---|
| OpenLDAP, Keycloak | Versionado exacto y recuperación en segundos. Keycloak es **inmutable**: el realm se importa desde Git, los usuarios vienen de LDAP y la llave de firma está en la VM |
| docker-mailserver | Postfix, Dovecot, OpenDKIM y OpenDMARC preintegrados; se configura solo con archivos |
| Roundcube (webmail) | Interfaz web para revisar los buzones (por ejemplo las alertas que llegan a `soporte@`) sin instalar un cliente. Es *stateless*: el correo vive en docker-mailserver, Roundcube solo lo muestra. Se publica solo dentro del laboratorio (`10.10.140.10:8081`) |
| Zabbix (servidor, web, PostgreSQL) | Imágenes oficiales; evita compilar o instalar decenas de paquetes |
| Portal, PostgreSQL, Caddy (nube) | Mismo artefacto en local y en la nube; Caddy obtiene HTTPS automático |

**Qué NO se contenedoriza:** BIND (DNS base de todo; si Docker falla, el DNS debe seguir), mdadm y
Samba (necesitan acceso directo a discos y al kernel), los agentes Zabbix (deben ver el host real) y
WireGuard (módulo del kernel y ruteo del host).

## Consecuencias aceptadas
- **Roundcube no usa el SSO de Keycloak:** entra con la cuenta del buzón. Integrarlo exigiría que Dovecot
  acepte tokens OAuth (XOAUTH2/OAUTHBEARER), una configuración que no aporta a los requisitos del proyecto;
  el SSO se demuestra con el portal y Zabbix. Tampoco tiene HTTPS porque no sale del laboratorio.
- Docker pone la cadena FORWARD en DROP; el túnel necesita reglas en `DOCKER-USER` (ver `wg0.conf.j2`).
- Se eligió Docker sobre Podman (que se usó en U8) porque las imágenes de los servicios lo documentan con Compose.

## Fuentes
- docs.docker.com/compose · docker-mailserver.github.io · github.com/roundcube/roundcubemail-docker · keycloak.org/server/containers · zabbix.com/documentation/7.0/en/manual/installation/containers
