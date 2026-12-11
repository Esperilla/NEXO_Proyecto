# Costos y destrucción de los recursos de nube

Entregable 8. Este documento tiene dos partes: el **costo real** de la nube durante el proyecto y la
**evidencia de destrucción** al cierre. Las dos se obtienen con código, no a mano.

## 1. Costo real

Fuente: API de Cost Management de Azure, a nivel de toda la suscripción Azure for Students. Se reproduce con:

```powershell
.\scripts\consultar-costos.ps1 -Desde 2026-12-01
```

Corte del **2026-12-09**, que cubre del 2026-12-01 al 2026-12-09. Cost Management publica el consumo con 24 a 72 h
de retraso, así que las últimas horas pueden no aparecer todavía.

| Servicio | Medidor | Cantidad | USD |
|---|---|---|---|
| Virtual Network | Standard IPv4 Static Public IP | 146.16 h | 0.73 |
| Storage | S4 LRS Disk (disco del SO, HDD estándar de 32 GB) | 0.19 meses | 0.30 |
| Virtual Machines | **B2ats v2 - Free** | 23.23 h | **0.00** |
| Storage | Operaciones de disco y de Blob (respaldos) | — | 0.00 |
| Bandwidth | Transferencia de datos | 0.12 GB | 0.00 |
| | | **Total** | **1.03 USD** |

- **Consumo del crédito:** 1.03 de 100 USD (~1 %).
- **Todo el costo está en `rg-nexo-sierraverde`.** Fuera de él solo existe `NetworkWatcherRG`, que Azure crea por su
  cuenta y no cobra (ver 3.2).
- **La VM no costó nada.** Azure for Students incluye horas gratuitas mensuales de la serie B (medidor
  `B2ats v2 - Free`). Fue una consecuencia de elegir `Standard_B2ats_v2` cuando `B1ms` no tenía capacidad
  (ADR-04), no un objetivo del diseño.
- **La IP pública cobra aunque la VM esté apagada.** Una IP estática se paga por hora mientras exista. Por eso
  es el concepto más caro, y por eso al cierre se destruye todo y no basta con apagar la VM.

### Comparación con lo estimado (ADR-04)

| Concepto | Estimado en ADR-04 (precio de lista, 24/7) | Real observado |
|---|---|---|
| VM `B2ats_v2` | ~6.90 USD/mes | 0 USD (horas gratuitas de Azure for Students) |
| Disco del SO (S4, 32 GB) | ~1.50 USD/mes | ~1.54 USD/mes (prorrateado: 0.30 USD en 9 días) |
| IP pública estática | ~3.65 USD/mes | 0.005 USD/h (0.73 USD por 146 h) |
| Blob Storage (respaldos) | <0.10 USD/mes | <0.01 USD |
| **Total mensual 24/7** | **~12.15 USD** | **~5.30 USD** mientras apliquen las horas gratuitas; ~12.15 USD sin ellas |

La estimación del ADR-04 sigue siendo el escenario correcto para una suscripción de pago.

## 2. Controles de gasto aplicados

| Control | Dónde está en el código | Efecto |
|---|---|---|
| Etiquetas en todos los recursos (`centro_costo=ti-xalapa`, `proyecto`, `empresa`, `ambiente`, `gestionado_por`) | `tofu/main.tf` | El costo se puede filtrar por centro de costo; ningún recurso queda sin etiqueta |
| Apagado automático diario a las 23:00 (hora del centro de México) | `tofu/main.tf` (`azurerm_dev_test_global_vm_shutdown_schedule`) | La VM no consume cómputo de noche (la IP y el disco sí cobran) |
| Retención de 30 días en Blob | `tofu/main.tf` (política de ciclo de vida) | Los respaldos viejos se borran solos |
| Tamaño mínimo viable (`B2ats_v2` + 2 GB de swap) | `.env` (`NEXO_AZ_VM_SIZE`) y `tofu/cloud-init.yaml.tftpl` | Medido en el informe de rendimiento: soporta la línea base de 150 usuarios |
| Un solo grupo de recursos | `tofu/main.tf` | Destruir el grupo destruye todo |
| Destrucción con código al cierre | `.\nexo.ps1 down` | Ver sección 3 |

**Mejora pendiente:** un presupuesto de Azure con aviso por correo al 80 %. No se automatizó porque los
presupuestos en Azure for Students se administran desde el portal de la suscripción patrocinada.

## 3. Destrucción al cierre

### 3.1 Procedimiento

Se ejecuta **después de la defensa** (en ella la nube debe estar activa):

```powershell
.\nexo.ps1 down
```

En este orden, `down`:
1. Ejecuta `tofu destroy`, que borra el grupo `rg-nexo-sierraverde` con todo su contenido: VM, disco, IP,
   red, NSG, cuenta de respaldos y programación de apagado.
2. Borra el Network Watcher que Azure crea solo (ver 3.2).
3. Ejecuta `vagrant destroy -f`, que destruye las 4 VM del laboratorio y sus discos RAID.
4. **Genera la evidencia** en `docs/evidencia/destruccion-<fecha>.md`. Esta comprueba que:
   - ya no existe el grupo de recursos del proyecto ni `NetworkWatcherRG`;
   - no queda ningún recurso con la etiqueta `proyecto=nexo-como-codigo`;
   - el estado de OpenTofu está vacío;
   - las VM del laboratorio ya no existen.

   Si algo quedó, `down` termina con error.

Después se hace commit del archivo de evidencia generado.

### 3.2 Recurso creado fuera de OpenTofu

Al revisar la suscripción el 2026-12-09 se encontró el grupo `NetworkWatcherRG` con
`NetworkWatcher_northcentralus`. **Azure lo crea automáticamente** la primera vez que se crea una red virtual en
una región, así que no aparece en el estado de OpenTofu y `tofu destroy` no lo borraría. No tiene costo, pero
dejarlo incumpliría "todos los recursos de nube se destruyen al cierre". Por eso `down` lo elimina
explícitamente: borra solo el Network Watcher de la región del proyecto, y el grupo solo si queda vacío.

### 3.3 Evidencia

| Fecha | Archivo generado | Resultado |
|---|---|---|
| _(se llena al cierre)_ | `docs/evidencia/destruccion-AAAAMMDD-HHMMSS.md` | |

Como respaldo visual, conviene agregar una captura del portal de Azure ("Grupos de recursos" vacío) y una de
*Cost Management* con el costo final.

## Fuentes
- learn.microsoft.com/azure/cost-management-billing/costs/manage-automation (API de consulta de costos)
- learn.microsoft.com/azure/network-watcher/network-watcher-create (creación automática de Network Watcher)
- azure.microsoft.com/pricing/details/ip-addresses · azure.microsoft.com/pricing/details/managed-disks
