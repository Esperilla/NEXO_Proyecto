# Costo real del proyecto en Azure, por medidor, desde la API de Cost Management.
# Uso:  .\scripts\consultar-costos.ps1 [-Desde 2026-12-01] [-Hasta 2026-12-31]
# Requiere `az login`. Cost Management tiene un retraso de 24-72 h y limita la frecuencia de consultas
# (error 429), por eso reintenta.
param(
  [string]$Desde = '2026-12-01',
  [string]$Hasta = (Get-Date -Format 'yyyy-MM-dd')
)
$ErrorActionPreference = 'Stop'
$sub = & az account show --query id -o tsv
$url = "https://management.azure.com/subscriptions/$sub/providers/Microsoft.CostManagement/query?api-version=2023-11-01"
$cuerpo = New-TemporaryFile
@{
  type       = 'ActualCost'
  timeframe  = 'Custom'
  timePeriod = @{ from = "${Desde}T00:00:00Z"; to = "${Hasta}T23:59:59Z" }
  dataset    = @{
    granularity = 'None'
    aggregation = @{ costo = @{ name = 'Cost'; function = 'Sum' }; cantidad = @{ name = 'UsageQuantity'; function = 'Sum' } }
    grouping    = @(@{ type = 'Dimension'; name = 'ServiceName' }, @{ type = 'Dimension'; name = 'Meter' })
  }
} | ConvertTo-Json -Depth 6 | Set-Content $cuerpo -Encoding utf8NoBOM

for ($i = 1; $i -le 8; $i++) {
  $r = & az rest --method post --url $url --body "@$cuerpo" 2>&1
  if ($LASTEXITCODE -eq 0) { break }
  Write-Host "Cost Management ocupado (intento $i), reintentando en 30 s..." -ForegroundColor Yellow
  Start-Sleep 30
}
Remove-Item $cuerpo
if ($LASTEXITCODE -ne 0) { throw "Cost Management no respondió: $r" }

$p = ($r | ConvertFrom-Json).properties
$col = @{}; for ($c = 0; $c -lt $p.columns.Count; $c++) { $col[$p.columns[$c].name] = $c }
$filas = $p.rows | ForEach-Object {
  [pscustomobject]@{
    Servicio = $_[$col.ServiceName]
    Medidor  = $_[$col.Meter]
    Cantidad = [math]::Round([double]$_[$col.UsageQuantity], 2)
    USD      = [math]::Round([double]$_[$col.Cost], 4)
  }
} | Sort-Object USD -Descending
"Costo real de Azure del $Desde al $Hasta (consultado {0:yyyy-MM-dd HH:mm})" -f (Get-Date)
$filas | Format-Table -AutoSize
"TOTAL: {0:N2} USD" -f (($filas | Measure-Object USD -Sum).Sum)
