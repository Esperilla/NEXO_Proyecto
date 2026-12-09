# Ficha técnica as-built — NEXO como Código

> Generada automáticamente por `ansible/asbuilt.yml` el 2026-12-02 02:11.
> No editar a mano: refleja el estado real de los nodos al momento de generarla.

## Nodos del laboratorio

| Nodo | Sede | Rol | SO | Kernel/versión | vCPU | RAM (MB) | IP |
|---|---|---|---|---|---|---|---|
| `xal-dc01` | Xalapa | DNS, LDAP, Keycloak (SSO), gateway WireGuard | Debian 13.1 | 6.12.48+deb13-amd64 | 2 | 1469 | 10.10.130.10 |
| `coa-srv01` | Coatepec | Correo (SPF/DKIM/DMARC), RAID5 + NAS Samba, respaldos | Debian 13.1 | 6.12.48+deb13-amd64 | 1 | 967 | 10.10.140.10 |
| `hua-mon01` | Huatusco | Zabbix, controlador Ansible, cliente Linux del NAS | Debian 13.1 | 6.12.48+deb13-amd64 | 2 | 1721 | 10.10.150.10 |
| `cor-win01` | Cordoba | Windows Server 2025: agente Zabbix, cliente Windows del NAS | Microsoft Windows Server 2025 Standard Evaluation 10.0.26100.0 | 10.0.26100.0 | 2 | 2048 | 10.10.160.10 |

## Nube pública (Azure, creada con OpenTofu)

| Elemento | Valor |
|---|---|
| Portal (HTTPS) | https://nexosv01-portal.northcentralus.cloudapp.azure.com |
| IP pública | 135.232.210.105 |
| Región | northcentralus |
| Tamaño de VM | Standard_B2ats_v2 (Ubuntu 24.04) |
| Contenedores | portal (Flask/Gunicorn), db (PostgreSQL 17), caddy (HTTPS Let's Encrypt) |
| Respaldo de objetos | cuenta `nexosv01respaldos`, contenedor `respaldos` (identidad administrada, retención 30 días) |
| Túnel | WireGuard 10.10.200.1 (nube) ↔ 10.10.200.2 (xal-dc01), UDP 51820 solo desde la IP del laboratorio |

## Contenedores por nodo

**xal-dc01:** keycloak (quay.io/keycloak/keycloak:26.4.0), openldap (osixia/openldap:1.5.0)

**coa-srv01:** mailserver (ghcr.io/docker-mailserver/docker-mailserver:15.1.0)

**hua-mon01:** zabbix-web (zabbix/zabbix-web-nginx-pgsql:alpine-7.0.22), zabbix-server (zabbix/zabbix-server-pgsql:alpine-7.0.22), zabbix-db (postgres:16-alpine)

## Almacenamiento (coa-srv01)

| Dispositivo | Tamaño | Montaje |
|---|---|---|
| /dev/mapper/debian--13--vg-root | 58.8 GB | / |
| /dev/md0 | 3.9 GB | /srv/nas |

## Red

| Red | Uso |
|---|---|
| 10.10.128.0/18 | Laboratorio (host-only VMware) |
| 10.10.100.0/24 | VNet Azure |
| 10.10.200.0/24 | Túnel WireGuard |

## Servicios y puertos

| Servicio | Nodo | Puerto |
|---|---|---|
| DNS BIND | xal-dc01 | 53/udp,tcp |
| OpenLDAP | xal-dc01 | 389/tcp |
| Keycloak | xal-dc01 | 8080/tcp |
| WireGuard | xal-dc01 ↔ Azure | 51820/udp |
| SMTP / Submission / IMAPS | coa-srv01 | 25, 587, 993/tcp |
| Samba (NAS) | coa-srv01 | 445/tcp |
| Zabbix servidor / web | hua-mon01 | 10051 / 8080/tcp |
| Portal HTTPS | Azure | 443/tcp |
| PostgreSQL (solo túnel) | Azure 10.10.200.1 | 5432/tcp |
