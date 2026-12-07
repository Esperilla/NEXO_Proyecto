# Arquitectura de NEXO como Código

## 1. Plan de direccionamiento (10.10.0.0/16)

| Red | Uso | Dónde vive |
|---|---|---|
| 10.10.128.0/18 | Segmento del laboratorio on-premise (red host-only de VMware) | Vagrant (`Vagrantfile`) |
| 10.10.130.0/24 | Xalapa — `xal-dc01` 10.10.130.10 | inventario Ansible |
| 10.10.140.0/24 | Coatepec — `coa-srv01` 10.10.140.10 | inventario Ansible |
| 10.10.150.0/24 | Huatusco — `hua-mon01` 10.10.150.10 | inventario Ansible |
| 10.10.160.0/24 | Córdoba — `cor-win01` 10.10.160.10 | inventario Ansible |
| 10.10.100.0/24 | VNet de Azure; `nube-portal01` 10.10.100.4 | OpenTofu (`tofu/main.tf`) |
| 10.10.200.0/24 | Túnel WireGuard: 10.10.200.1 nube · 10.10.200.2 Xalapa | OpenTofu + rol `wireguard` |

> **Decisión:** el laboratorio usa una sola red /18 porque las cuatro "sedes" son VM en el mismo
> anfitrión; el tercer octeto identifica la sede. Se eligió /18 (y no /16) para que la VNet de Azure y
> el túnel queden **fuera** del segmento local y se enruten por el gateway de Xalapa. Se usa el bloque
> 10.10.128.0/18 porque en el anfitrión las redes 10.10.10.0/24 (vmnet2) y 10.10.20.0/24 (NAT, vmnet8)
> ya estaban ocupadas por prácticas anteriores; el patrón de sede se conserva (Xalapa .130, Coatepec .140,
> Huatusco .150, Córdoba .160).

## 2. Diagrama lógico y de red

```mermaid
flowchart LR
  subgraph LAB["Laboratorio on-premise · VMware Workstation · 10.10.128.0/18"]
    direction TB
    XAL["xal-dc01 · Xalapa · Debian 13<br/>BIND DNS · OpenLDAP🐳 · Keycloak🐳<br/>gateway WireGuard"]
    COA["coa-srv01 · Coatepec · Debian 13<br/>docker-mailserver🐳 (SPF/DKIM/DMARC) · webmail Roundcube🐳<br/>RAID5 mdadm · NAS Samba"]
    HUA["hua-mon01 · Huatusco · Debian 13<br/>Zabbix 7.0🐳 · controlador Ansible<br/>cliente NAS Linux"]
    COR["cor-win01 · Córdoba<br/>Windows Server 2025<br/>agente Zabbix 2 · cliente NAS (Z:)"]
  end
  subgraph AZ["Azure · rg-nexo-sierraverde · 10.10.100.0/24"]
    VM["nube-portal01 · Ubuntu 24.04<br/>Caddy HTTPS🐳 → Portal Flask🐳 → PostgreSQL🐳"]
    BLOB[("Blob Storage<br/>respaldos")]
  end
  USR(("Cliente / auditor<br/>internet"))

  XAL <== "WireGuard UDP 51820<br/>10.10.200.0/24" ==> VM
  USR -- "HTTPS 443" --> VM
  VM -- "OIDC (backchannel por túnel)" --> XAL
  HUA -- "SAML" --> XAL
  XAL -- "LDAP 389 (federación)" --> XAL
  COA -- "pg_dump por túnel → NAS" --> VM
  VM -- "pg_dump → identidad administrada" --> BLOB
  HUA -- "SMB 445" --> COA
  COR -- "SMB 445" --> COA
  HUA -- "alertas SMTP 25" --> COA
  XAL & COA & COR & VM -. "agente activo 10051" .-> HUA
```

## 3. Flujos

**Autenticación (U5).** OpenLDAP es la fuente de identidades, con una OU por sede. Keycloak federa LDAP
en solo lectura. El portal usa OIDC: el navegador se redirige a Keycloak y el portal canjea el código
por el túnel. Zabbix usa SAML con el mismo realm. El mismo usuario, `auditor.prueba`, entra a ambos.

**Monitoreo (U1).** Cada nodo, incluidos el de Windows y el de la nube, corre un agente activo con
`HostMetadata`. Las acciones de autorregistro de Zabbix lo dan de alta, lo agrupan y le enlazan la
plantilla de su sede. Las alertas salen por SMTP hacia el correo de Coatepec y se leen en el webmail Roundcube
(`http://10.10.140.10:8081`, buzón `soporte`).

**Respaldos (U4).** La BD de trazabilidad se respalda (1) cada hora hacia Blob Storage desde la propia
VM, que se autentica con su identidad administrada y sin llaves, y (2) cada 6 h hacia el NAS RAID5 de
Coatepec mediante `pg_dump` por el túnel. Al reconstruir la VM de la nube, `arrancar.sh` restaura
automáticamente el último respaldo de Blob.

**Reglas de red mínimas (U7).**

| Origen | Destino | Puerto | Motivo |
|---|---|---|---|
| Internet | portal | TCP 443, 80 | HTTPS y el reto ACME de Let's Encrypt |
| IP pública del laboratorio (/32) | portal | UDP 51820 | túnel WireGuard |
| — | portal | 22, 5432 | **cerrados**: la administración y la BD solo se alcanzan por el túnel |

## 4. Dependencias entre servicios (orden de construcción)

1. **OpenTofu** crea la red, el almacenamiento y la VM de Azure, genera las llaves WireGuard y escribe `.secrets/wg-lab.json`.
2. **Vagrant** crea las VM en este orden: `xal-dc01` → `coa-srv01` → `cor-win01` → `hua-mon01` (controlador al final).
3. **Ansible (`site.yml`)** configura en este orden: base y Docker → túnel, LDAP y Keycloak → RAID, NAS y correo (genera DKIM) → zona DNS (publica DKIM) → Windows → Zabbix (todos los nodos ya existen y se autorregistran).
