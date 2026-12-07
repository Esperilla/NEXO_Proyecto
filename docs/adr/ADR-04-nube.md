# ADR-04 · Nube pública

**Estado:** aceptado · **Responsable:** Jorge Gael Hernández Marcial · **Fecha:** 2026-12-05 · **Actualizado:** 2026-12-07 (región y consecuencias)

## Contexto
El portal de trazabilidad (web + BD) debe publicarse con HTTPS en una nube pública, conectado de forma
segura con el laboratorio y con respaldo a almacenamiento de objetos, usando créditos educativos.

## Opciones consideradas
1. **Azure for Students** (100 USD, sin tarjeta)
2. AWS Academy Learner Lab
3. Google Cloud (créditos educativos)

## Criterios de comparación
| Criterio | Azure for Students | AWS Academy | GCP |
|---|---|---|---|
| Credenciales para IaC | `az login`, con renovación periódica del MFA que exige el tenant universitario | Caducan cada sesión (~4 h): hay que recargarlas en cada `apply` | Requiere tarjeta o cupón |
| Destrucción limpia | Un grupo de recursos = una unidad de borrado | Por recurso | Por proyecto |
| Identidad administrada para respaldos (sin llaves) | Sí | Sí (rol de instancia limitado en Academy) | Sí |
| DNS público gratuito con HTTPS | `<label>.<region>.cloudapp.azure.com` | Requiere IP o Route 53 | Requiere dominio |

### Región

| Región | Ventajas | Disponible en Azure for Students | Resultado |
|---|---|---|---|
| **Mexico Central** (Querétaro) | Menor latencia hacia las sedes y los clientes; los datos de trazabilidad y de usuarios quedan en México (residencia de datos, LFPDPPP) | **No**: la política de la suscripción no la permite | Descartada por la política; sería la elección con una suscripción de pago |
| South Central US (Texas) | Cercana a Veracruz | **No**: error 403 `RequestDisallowedByAzure` al desplegar | Descartada (así se descubrió la política) |
| **North Central US** (Illinois) | Menor latencia de las permitidas (~60–70 ms medidos por el túnel) | Sí | **Elegida** |
| West US / Brazil South / Chile Central / Belgium Central | — | Sí | Descartadas por mayor latencia |

La política "Allowed resource deployment regions" se consultó con `az policy assignment list`.

## Decisión
**Azure for Students**, región **North Central US** (Illinois): la de menor latencia hacia Veracruz entre
las que permite la suscripción de estudiante. La región es una variable de `.env` (`NEXO_AZ_REGION`): con
una suscripción de pago, migrar a Mexico Central es cambiar una línea y ejecutar `.\nexo.ps1 up`, después de
verificar en esa región la disponibilidad del tamaño de VM y el precio.

- **Costo mensual estimado** (precios de lista, si se agotaran los créditos):

| Recurso | USD/mes aprox. |
|---|---|
| VM Standard_B2ats_v2, 2 vCPU AMD / 1 GB (encendida 24/7) | ~6.90 |
| Disco del SO Standard HDD 30 GB | ~1.50 |
| IP pública Standard estática | ~3.65 |
| Blob Storage LRS (<1 GB) y transacciones | <0.10 |
| **Total** | **~12.15** (≈ 8 USD con el apagado automático a las 23:00 y encendido solo en horario laboral) |

> Se planeó `Standard_B1ms`, pero Azure respondió `SkuNotAvailable` (sin capacidad) en North Central US.
> `B2ats_v2` sí estaba disponible, cuesta menos y compensa su 1 GB de RAM con 2 GB de swap.

- **Latencia:** ~60–80 ms desde Veracruz a North Central US (se mide en el informe de rendimiento).
- **Riesgo de dependencia del proveedor:** bajo a medio. El portal es un contenedor con PostgreSQL estándar; lo único específico de Azure está en `tofu/main.tf` y en la autenticación IMDS de los scripts de respaldo. Migrar a otra nube implica reescribir solo `tofu/`.

## Consecuencias aceptadas
- Las credenciales de Azure son las de la persona (`az login`), no de un principal de servicio. Es aceptable para un solo operador.
- Controles de gasto: etiquetas `centro_costo` en todo, apagado automático diario, retención de 30 días en Blob y `.\nexo.ps1 down` al cierre.
- El apagado nocturno deja el portal sin servicio de 23:00 a la siguiente construcción o encendido: es un control de laboratorio; en producción se quitaría (~12 USD/mes).
- **Mejora pendiente:** no hay alerta de presupuesto de Azure; se agregaría un presupuesto con aviso por correo al 80 %.
- Los datos quedan fuera de México por la restricción de regiones de la suscripción de estudiante.

## Fuentes
- azure.microsoft.com/pricing/calculator · learn.microsoft.com/azure/virtual-machines/instance-metadata-service · learn.microsoft.com/azure/education-hub
