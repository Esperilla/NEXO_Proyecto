# Informe de rendimiento — Portal de trazabilidad

> Generado por `scripts/informe-rendimiento.py` a partir de la prueba `20261202-013845` (2026-12-01 19:38 hora del centro de México).
> Los datos crudos están en `loadtest/resultados/20261202-013845/`.

## 1. Qué se probó

| Elemento | Valor |
|---|---|
| Sistema bajo prueba | Portal de trazabilidad en Azure (`https://nexosv01-portal.northcentralus.cloudapp.azure.com`) |
| Infraestructura | VM `Standard_B2ats_v2` (2 vCPU AMD, 1 GB RAM + 2 GB swap), Caddy → Gunicorn (2 procesos × 4 hilos) → PostgreSQL 17 |
| Escenario | Clientes que consultan la trazabilidad de un lote al azar (`/consulta`, ruta pública del QR) y 10 % `/salud`, con 0.5 s entre peticiones |
| Herramienta | k6 0.54 en contenedor, ejecutado desde `hua-mon01` a través de internet (como un cliente real) |
| Rampa | 10 → 25 → 50 → 100 → 150 → 200 usuarios virtuales; 15 s de subida y 45 s sostenidos por escalón |
| Objetivo de servicio (SLO) | p95 < 800 ms y errores < 1 % |

## 2. Resultados globales

| Métrica | Valor |
|---|---|
| Peticiones totales | 52353 |
| Throughput promedio | 133.6 peticiones/s |
| Latencia media / p95 / máxima | 162 / 361 / 3934 ms |
| Tasa de error | 0.00 % |

## 3. Línea base de capacidad por escalón

| Usuarios concurrentes | Peticiones/s | p50 (ms) | p95 (ms) | Máx (ms) | Errores | Cumple SLO |
|---|---|---|---|---|---|---|
| 10 | 18.9 | 70 | 81 | 3934 | 0.00 % | ✅ |
| 25 | 46.7 | 72 | 83 | 3539 | 0.00 % | ✅ |
| 50 | 92.5 | 74 | 91 | 3215 | 0.00 % | ✅ |
| 100 | 184.7 | 78 | 130 | 2597 | 0.00 % | ✅ |
| 150 | 255.7 | 129 | 187 | 2157 | 0.00 % | ✅ |
| 200 | 255.7 | 328 | 412 | 2091 | 0.00 % | ✅ |

**Umbral de capacidad:** El servidor se **satura en ~256 peticiones/s**: al pasar de 150 a 200 usuarios el throughput ya no crece (256 → 256 pet/s) y la mediana sube de 129 a 328 ms porque las peticiones esperan en cola. El SLO todavía se cumple con 200 usuarios (p95 412 ms), pero sin margen. **Línea base de capacidad declarada: 150 usuarios concurrentes / ~256 peticiones/s.**

![Throughput](img/rendimiento-throughput.png)

![Latencia](img/rendimiento-latencia.png)

## 4. Correlación con el monitoreo (Zabbix)

Durante la ventana de la prueba, Zabbix registró en `nube-portal01` (agente activo, a través del túnel WireGuard):

| Recurso | Máximo | Promedio |
|---|---|---|
| CPU | 99.5 % | 46.4 % |
| Carga (1 min) | 5.17 | — |
| Memoria | 51.6 % | — |

![Zabbix](img/rendimiento-zabbix.png)

## 5. Interpretación

- **Latencia base:** con pocos usuarios la latencia está dominada por la red (laboratorio en Veracruz → Azure North Central US, ~60–70 ms de RTT medido en el túnel) más el *handshake* TLS, no por el servidor.
- **Cuello de botella:** la VM tiene 2 vCPU y 1 GB de RAM. Zabbix registró CPU máxima de 99.5 % y carga de 5.17 (más de 2 = más trabajo que núcleos). Como la CPU llegó a ~100 % justo cuando el throughput dejó de crecer, **el límite es de cómputo** (Gunicorn + PostgreSQL + Caddy compartiendo 2 vCPU), no de memoria (52 % máx.) ni de red.
- **Uso en operación:** el disparador "Portal de trazabilidad HTTPS detenido" de Zabbix cubre la disponibilidad; para capacidad se recomienda alertar cuando la CPU de `nube-portal01` supere el valor observado en el umbral durante más de 5 minutos.
- **Escalamiento:** subir a `Standard_B2als_v2` (4 GB) o aumentar procesos de Gunicorn; ambos cambios son una línea en `.env` / `Dockerfile` y se aplican con `.\nexo.ps1 reconstruir nube` (RTO medido ~7 min).
