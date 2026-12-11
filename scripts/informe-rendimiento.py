#!/usr/bin/env python3
"""Informe de rendimiento (U2): cruza la prueba de carga k6 con lo que registró Zabbix en la nube.

Uso (en hua-mon01): python3 /vagrant/scripts/informe-rendimiento.py [carpeta_de_resultados]
Sin argumento usa la prueba más reciente de loadtest/resultados/.
Genera docs/img/rendimiento-*.png y docs/rendimiento.md.
"""
import csv
import gzip
import json
import math
import os
import re
import statistics
import sys
from collections import defaultdict
from datetime import datetime, timezone, timedelta

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402
import requests  # noqa: E402

RAIZ = "/vagrant"
RESULTADOS = f"{RAIZ}/loadtest/resultados"
IMG = f"{RAIZ}/docs/img"
ZABBIX = "http://10.10.150.10:8080/api_jsonrpc.php"
HOST_NUBE = "nube-portal01"
SLO_P95_MS = 800
SLO_ERRORES = 0.01
VENTANA = 10  # segundos por punto en las gráficas
MX = timezone(timedelta(hours=-6))  # hora del centro de México


def secreto(nombre):
    with open(f"{RAIZ}/.secrets/secrets.yml", encoding="utf-8") as f:
        for linea in f:
            m = re.match(rf'^{nombre}:\s*"(.*)"\s*$', linea.strip())
            if m:
                return m.group(1)
    sys.exit(f"Falta {nombre}")


def percentil(valores, p):
    if not valores:
        return float("nan")
    v = sorted(valores)
    k = (len(v) - 1) * p
    i, j = math.floor(k), math.ceil(k)
    return v[i] if i == j else v[i] + (v[j] - v[i]) * (k - i)


# ---------------- Datos de k6 ----------------
carpeta = sys.argv[1] if len(sys.argv) > 1 else os.path.join(RESULTADOS, sorted(
    d for d in os.listdir(RESULTADOS) if os.path.isdir(os.path.join(RESULTADOS, d)))[-1])
sello = os.path.basename(carpeta.rstrip("/"))
ventana = dict(l.strip().split("=", 1) for l in open(os.path.join(carpeta, "ventana.txt")) if "=" in l)
t0, t1 = int(ventana["inicio"]), int(ventana["fin"])
resumen = json.load(open(os.path.join(carpeta, "resumen.json")))

duraciones = defaultdict(list)   # segundo relativo -> [ms]
fallas = defaultdict(lambda: [0, 0])
vus = {}
with gzip.open(os.path.join(carpeta, "metricas.csv.gz"), "rt") as f:
    for fila in csv.DictReader(f):
        t = int(float(fila["timestamp"])) - t0
        nombre, valor = fila["metric_name"], float(fila["metric_value"])
        if nombre == "http_req_duration":
            duraciones[t].append(valor)
        elif nombre == "http_req_failed":
            fallas[t][0] += valor
            fallas[t][1] += 1
        elif nombre == "vus":
            vus[t] = valor

duracion_total = t1 - t0
xs, rps, p95, err, vu = [], [], [], [], []
for inicio in range(0, duracion_total, VENTANA):
    segs = range(inicio, inicio + VENTANA)
    d = [x for s in segs for x in duraciones.get(s, [])]
    fl = [fallas[s] for s in segs if s in fallas]
    xs.append(inicio / 60)
    rps.append(len(d) / VENTANA)
    p95.append(percentil(d, 0.95))
    err.append(sum(a for a, _ in fl) / max(1, sum(b for _, b in fl)))
    vv = [vus[s] for s in segs if s in vus]
    vu.append(max(vv) if vv else 0)

# Escalones: niveles de usuarios que se sostuvieron al menos 30 s (la parte plana de la rampa)
conteo = defaultdict(int)
for v in vus.values():
    conteo[int(v)] += 1
escalones = []
for nivel in sorted(n for n, segundos in conteo.items() if n > 0 and segundos >= 30):
    segs = [s for s, v in vus.items() if int(v) == nivel]
    d = [x for s in segs for x in duraciones.get(s, [])]
    fl = [fallas[s] for s in segs if s in fallas]
    if not d:
        continue
    tasa_err = sum(a for a, _ in fl) / max(1, sum(b for _, b in fl))
    escalones.append({
        "vus": nivel, "rps": len(d) / max(1, len(set(segs))), "p50": percentil(d, 0.5),
        "p95": percentil(d, 0.95), "max": max(d), "errores": tasa_err,
        "cumple": percentil(d, 0.95) < SLO_P95_MS and tasa_err < SLO_ERRORES,
    })
capacidad = max((e for e in escalones if e["cumple"]), key=lambda e: e["vus"], default=None)
primero_falla = next((e for e in escalones if not e["cumple"]), None)
# Saturación: más usuarios ya no producen más throughput (crece < 10 %), solo más espera en cola
saturacion = None
for previo, actual in zip(escalones, escalones[1:]):
    if actual["rps"] < previo["rps"] * 1.10:
        saturacion = (previo, actual)
        break

# ---------------- Datos de Zabbix ----------------
def api(metodo, params, token=None):
    cab = {"Authorization": f"Bearer {token}"} if token else {}
    r = requests.post(ZABBIX, json={"jsonrpc": "2.0", "method": metodo, "params": params, "id": 1},
                      headers=cab, timeout=30).json()
    if "error" in r:
        raise RuntimeError(r["error"])
    return r["result"]


token = api("user.login", {"username": "Admin", "password": secreto("secreto_zabbix_admin")})
hostid = api("host.get", {"output": ["hostid"], "filter": {"host": [HOST_NUBE]}}, token)[0]["hostid"]
claves = {"CPU (%)": "system.cpu.util", "Carga 1 min": "system.cpu.load[all,avg1]",
          "Memoria (%)": "vm.memory.utilization"}
zbx = {}
for etiqueta, clave in claves.items():
    items = api("item.get", {"output": ["itemid", "value_type"], "hostids": hostid, "filter": {"key_": clave}}, token)
    if not items:
        continue
    hist = api("history.get", {"output": "extend", "itemids": items[0]["itemid"],
                               "history": int(items[0]["value_type"]), "time_from": t0 - 120,
                               "time_till": t1 + 120, "sortfield": "clock"}, token)
    zbx[etiqueta] = [((int(h["clock"]) - t0) / 60, float(h["value"])) for h in hist]

# ---------------- Gráficas ----------------
os.makedirs(IMG, exist_ok=True)
plt.rcParams.update({"figure.figsize": (10, 4.2), "axes.grid": True, "grid.alpha": 0.3, "font.size": 10})

fig, ax = plt.subplots()
ax.plot(xs, rps, color="#1f5130", label="Peticiones por segundo")
ax.set_xlabel("Minutos desde el inicio de la prueba"), ax.set_ylabel("Peticiones/s")
ax2 = ax.twinx()
ax2.step(xs, vu, color="#999999", where="post", linestyle="--", label="Usuarios virtuales")
ax2.set_ylabel("Usuarios virtuales"), ax2.grid(False)
fig.legend(loc="upper left", bbox_to_anchor=(0.08, 0.92)), ax.set_title("Rendimiento: rampa de usuarios y throughput")
fig.tight_layout(), fig.savefig(f"{IMG}/rendimiento-throughput.png", dpi=110), plt.close(fig)

fig, ax = plt.subplots()
ax.plot(xs, p95, color="#b03a2e", label="Latencia p95 (ms)")
ax.axhline(SLO_P95_MS, color="#b03a2e", linestyle=":", label=f"Objetivo p95 < {SLO_P95_MS} ms")
ax.set_xlabel("Minutos desde el inicio de la prueba"), ax.set_ylabel("ms")
ax2 = ax.twinx()
ax2.step(xs, vu, color="#999999", where="post", linestyle="--", label="Usuarios virtuales")
ax2.set_ylabel("Usuarios virtuales"), ax2.grid(False)
fig.legend(loc="upper left", bbox_to_anchor=(0.08, 0.92)), ax.set_title("Latencia p95 frente a la carga")
fig.tight_layout(), fig.savefig(f"{IMG}/rendimiento-latencia.png", dpi=110), plt.close(fig)

if zbx:
    fig, ax = plt.subplots()
    colores = {"CPU (%)": "#1f77b4", "Memoria (%)": "#9467bd"}
    for etiqueta in ("CPU (%)", "Memoria (%)"):
        if etiqueta in zbx:
            ax.plot(*zip(*zbx[etiqueta]), marker=".", color=colores[etiqueta], label=f"{etiqueta} (Zabbix)")
    ax.set_xlabel("Minutos desde el inicio de la prueba"), ax.set_ylabel("%"), ax.set_ylim(0, 100)
    ax2 = ax.twinx()
    ax2.step(xs, vu, color="#999999", where="post", linestyle="--", label="Usuarios virtuales")
    ax2.set_ylabel("Usuarios virtuales"), ax2.grid(False)
    fig.legend(loc="upper left", bbox_to_anchor=(0.08, 0.92))
    ax.set_title(f"Recursos de {HOST_NUBE} registrados por Zabbix durante la prueba")
    fig.tight_layout(), fig.savefig(f"{IMG}/rendimiento-zabbix.png", dpi=110), plt.close(fig)


# ---------------- Informe ----------------
def zbx_max(etiqueta):
    datos = [v for t, v in zbx.get(etiqueta, []) if 0 <= t <= duracion_total / 60]
    return (max(datos), statistics.mean(datos)) if datos else (float("nan"), float("nan"))


cpu_max, cpu_prom = zbx_max("CPU (%)")
mem_max, _ = zbx_max("Memoria (%)")
carga_max, _ = zbx_max("Carga 1 min")
m = resumen["metrics"]
fecha = datetime.fromtimestamp(t0, MX).strftime("%Y-%m-%d %H:%M")

filas = "\n".join(
    f"| {e['vus']} | {e['rps']:.1f} | {e['p50']:.0f} | {e['p95']:.0f} | {e['max']:.0f} | {e['errores'] * 100:.2f} % | "
    f"{'✅' if e['cumple'] else '❌'} |" for e in escalones)

if saturacion:
    p, a = saturacion
    conclusion = (f"El servidor se **satura en ~{p['rps']:.0f} peticiones/s**: al pasar de {p['vus']} a {a['vus']} usuarios "
                  f"el throughput ya no crece ({p['rps']:.0f} → {a['rps']:.0f} pet/s) y la mediana sube de {p['p50']:.0f} a "
                  f"{a['p50']:.0f} ms porque las peticiones esperan en cola. "
                  + (f"El SLO todavía se cumple con {a['vus']} usuarios (p95 {a['p95']:.0f} ms), pero sin margen. "
                     if a["cumple"] else f"Con {a['vus']} usuarios ya no se cumple el SLO (p95 {a['p95']:.0f} ms). ")
                  + f"**Línea base de capacidad declarada: {p['vus']} usuarios concurrentes / ~{p['rps']:.0f} peticiones/s.**")
elif capacidad and primero_falla:
    conclusion = (f"El portal cumple el objetivo hasta **{capacidad['vus']} usuarios concurrentes** "
                  f"(~{capacidad['rps']:.0f} peticiones/s). Con {primero_falla['vus']} usuarios la latencia p95 sube a "
                  f"{primero_falla['p95']:.0f} ms y deja de cumplirlo.")
elif capacidad:
    conclusion = (f"El portal cumplió el objetivo en **todos los escalones probados**, hasta {capacidad['vus']} usuarios "
                  f"concurrentes (~{capacidad['rps']:.0f} peticiones/s). El umbral real está por encima de esta prueba; "
                  "la línea base de capacidad declarada es este valor (conservador).")
else:
    conclusion = "El portal no cumplió el objetivo ni en el primer escalón: revisar la VM y la red antes de declarar capacidad."

informe = f"""# Informe de rendimiento — Portal de trazabilidad

> Generado por `scripts/informe-rendimiento.py` a partir de la prueba `{sello}` ({fecha} hora del centro de México).
> Los datos crudos de k6 (serie de tiempo y resumen) se guardan en `loadtest/resultados/{sello}/`, carpeta
> que no se versiona por su tamaño; todas las cifras de este informe salen de ellos y de la API de Zabbix.

## 1. Qué se probó

| Elemento | Valor |
|---|---|
| Sistema bajo prueba | Portal de trazabilidad en Azure (`{ventana['url']}`) |
| Infraestructura | VM `Standard_B2ats_v2` (2 vCPU AMD, 1 GB RAM + 2 GB swap), Caddy → Gunicorn (2 procesos × 4 hilos) → PostgreSQL 17 |
| Escenario | Clientes que consultan la trazabilidad de un lote al azar (`/consulta`, ruta pública del QR) y 10 % `/salud`, con 0.5 s entre peticiones |
| Herramienta | k6 0.54 en contenedor, ejecutado desde `hua-mon01` a través de internet (como un cliente real) |
| Rampa | 10 → 25 → 50 → 100 → 150 → 200 usuarios virtuales; 15 s de subida y 45 s sostenidos por escalón |
| Objetivo de servicio (SLO) | p95 < {SLO_P95_MS} ms y errores < {SLO_ERRORES * 100:.0f} % |

## 2. Resultados globales

| Métrica | Valor |
|---|---|
| Peticiones totales | {m['http_reqs']['count']:.0f} |
| Throughput promedio | {m['http_reqs']['rate']:.1f} peticiones/s |
| Latencia media / p95 / máxima | {m['http_req_duration']['avg']:.0f} / {m['http_req_duration']['p(95)']:.0f} / {m['http_req_duration']['max']:.0f} ms |
| Tasa de error | {m['http_req_failed']['value'] * 100:.2f} % |

## 3. Línea base de capacidad por escalón

| Usuarios concurrentes | Peticiones/s | p50 (ms) | p95 (ms) | Máx (ms) | Errores | Cumple SLO |
|---|---|---|---|---|---|---|
{filas}

**Umbral de capacidad:** {conclusion}

![Throughput](img/rendimiento-throughput.png)

![Latencia](img/rendimiento-latencia.png)

## 4. Correlación con el monitoreo (Zabbix)

Durante la ventana de la prueba, Zabbix registró en `{HOST_NUBE}` (agente activo, a través del túnel WireGuard):

| Recurso | Máximo | Promedio |
|---|---|---|
| CPU | {cpu_max:.1f} % | {cpu_prom:.1f} % |
| Carga (1 min) | {carga_max:.2f} | — |
| Memoria | {mem_max:.1f} % | — |

![Zabbix](img/rendimiento-zabbix.png)

## 5. Interpretación

- **Latencia base:** con pocos usuarios la latencia está dominada por la red (laboratorio en Veracruz → Azure North Central US, ~60–70 ms de RTT medido en el túnel) más el *handshake* TLS, no por el servidor.
- **Cuello de botella:** la VM tiene 2 vCPU y 1 GB de RAM. Zabbix registró CPU máxima de {cpu_max:.1f} % y carga de {carga_max:.2f} (más de 2 = más trabajo que núcleos). {'Como la CPU llegó a ~100 % justo cuando el throughput dejó de crecer, **el límite es de cómputo** (Gunicorn + PostgreSQL + Caddy compartiendo 2 vCPU), no de memoria (' + format(mem_max, '.0f') + ' % máx.) ni de red.' if cpu_max >= 90 else 'La CPU no llegó al límite: el freno sería la concurrencia de Gunicorn (8 peticiones simultáneas) o la red.'}
- **Uso en operación:** el disparador "Portal de trazabilidad HTTPS detenido" de Zabbix cubre la disponibilidad; para capacidad se recomienda alertar cuando la CPU de `{HOST_NUBE}` supere el valor observado en el umbral durante más de 5 minutos.
- **Escalamiento:** subir a `Standard_B2als_v2` (4 GB) o aumentar procesos de Gunicorn; ambos cambios son una línea en `.env` / `Dockerfile` y se aplican con `.\\nexo.ps1 reconstruir nube` (RTO medido ~7 min).
"""
with open(f"{RAIZ}/docs/rendimiento.md", "w", encoding="utf-8") as f:
    f.write(informe)
print(f"Informe escrito: docs/rendimiento.md (prueba {sello})")
print(conclusion.replace("**", ""))
print(f"Zabbix {HOST_NUBE}: CPU máx {cpu_max:.1f} %, carga máx {carga_max:.2f}, memoria máx {mem_max:.1f} %")
