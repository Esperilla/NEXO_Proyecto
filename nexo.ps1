<#
.SYNOPSIS
  Punto de entrada único de "NEXO como Código" (Grupo Sierra Verde Agroindustrial).

.DESCRIPTION
  .\nexo.ps1 up           Construye TODO desde un entorno vacío: secretos -> nube -> laboratorio -> configuración -> validación
  .\nexo.ps1 down         Destruye TODO: recursos de nube (OpenTofu) y VM del laboratorio (Vagrant)
  .\nexo.ps1 nube         Solo nube (OpenTofu apply)
  .\nexo.ps1 lab          Solo VM del laboratorio (vagrant up, sin reconfigurar)
  .\nexo.ps1 configurar   Vuelve a aplicar Ansible sobre todos los nodos (corrige deriva)
  .\nexo.ps1 reconstruir <vm>   Destruye y recrea una sola VM y la reconfigura (simulacro)
  .\nexo.ps1 validar      Ejecuta las pruebas de evidencia (SSO, correo/DKIM, RAID, NAS, respaldos, monitoreo)
  .\nexo.ps1 idempotencia Ejecuta Ansible y falla si algo cambia (changed debe ser 0)
  .\nexo.ps1 secretos     Busca secretos en el historial de Git con gitleaks
  .\nexo.ps1 carga        Prueba de carga (k6) contra el portal
  .\nexo.ps1 estado       Muestra el estado de VM y nube
#>
[CmdletBinding()]
param(
  [Parameter(Position = 0)]
  [ValidateSet('up', 'down', 'nube', 'lab', 'configurar', 'reconstruir', 'validar', 'idempotencia', 'secretos', 'carga', 'estado')]
  [string]$Accion = 'up',
  [Parameter(Position = 1)]
  [string]$Objetivo
)

$ErrorActionPreference = 'Stop'
$Raiz     = $PSScriptRoot
$Secretos = Join-Path $Raiz '.secrets'
$Logs     = Join-Path $Raiz 'logs'
New-Item -ItemType Directory -Force -Path $Secretos, $Logs | Out-Null

function Write-Paso([string]$Texto) { Write-Host "`n==> $Texto" -ForegroundColor Cyan }

function Invoke-Comando {
  # Ejecuta un programa externo y detiene todo si falla
  param([string]$Exe, [string[]]$Argumentos, [string]$Dir = $Raiz)
  Push-Location $Dir
  try {
    & $Exe @Argumentos
    if ($LASTEXITCODE -ne 0) { throw "Falló: $Exe $($Argumentos -join ' ') (código $LASTEXITCODE)" }
  } finally { Pop-Location }
}

function Import-DotEnv {
  $archivo = Join-Path $Raiz '.env'
  if (-not (Test-Path $archivo)) {
    Copy-Item (Join-Path $Raiz '.env.example') $archivo
    Write-Host "Se creó .env a partir de .env.example (revísalo)." -ForegroundColor Yellow
  }
  foreach ($linea in Get-Content $archivo) {
    if ($linea -match '^\s*([A-Z0-9_]+)\s*=\s*(.*)\s*$') { Set-Item "env:$($Matches[1])" $Matches[2] }
  }
  # Discos de las VM fuera de OneDrive
  $env:VAGRANT_VMWARE_CLONE_DIRECTORY = $env:NEXO_VM_DIR
  $env:VAGRANT_DEFAULT_PROVIDER = 'vmware_desktop'
}

function New-Clave([int]$Largo = 24) {
  $alfabeto = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789'.ToCharArray()
  $bytes = [byte[]]::new($Largo)
  [System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
  -join ($bytes | ForEach-Object { $alfabeto[$_ % $alfabeto.Length] })
}

function Initialize-Secretos {
  # Genera las credenciales una sola vez; nunca se versionan (.secrets está en .gitignore)
  $yml = Join-Path $Secretos 'secrets.yml'
  if (-not (Test-Path $yml)) {
    Write-Paso 'Generando secretos en .secrets/secrets.yml'
    $nombres = 'secreto_ldap_admin', 'secreto_keycloak_admin', 'secreto_kc_cliente_portal', 'secreto_kc_cliente_zabbix',
               'secreto_usuario_prueba', 'secreto_buzones', 'secreto_zabbix_admin', 'secreto_zabbix_db',
               'secreto_portal_db', 'secreto_respaldo_db', 'secreto_portal_flask', 'secreto_nas'
    $lineas = @('# Generado por nexo.ps1. NO versionar. Rotar: borrar este archivo y ejecutar .\nexo.ps1 up')
    foreach ($n in $nombres) { $lineas += "${n}: `"$(New-Clave)`"" }
    # Contraseña predeterminada pública de la box de Vagrant; se guarda aquí para no tenerla en el repositorio
    $lineas += 'secreto_windows_vagrant: "vagrant"'
    Set-Content -Path $yml -Value $lineas -Encoding utf8
  }
  $llave = Join-Path $Secretos 'lab_ed25519'
  if (-not (Test-Path $llave)) {
    Write-Paso 'Generando llave SSH del laboratorio'
    # Start-Process pasa la línea tal cual: -N "" = sin frase de contraseña (igual en PowerShell 5.1 y 7)
    Start-Process -FilePath ssh-keygen -NoNewWindow -Wait `
      -ArgumentList "-q -t ed25519 -N `"`" -C nexo-lab -f `"$llave`""
    if (-not (Test-Path $llave)) { throw 'No se pudo generar la llave SSH del laboratorio' }
  }
}

function Get-Secretos {
  $tabla = @{}
  foreach ($l in Get-Content (Join-Path $Secretos 'secrets.yml')) {
    if ($l -match '^(\w+):\s*"(.*)"\s*$') { $tabla[$Matches[1]] = $Matches[2] }
  }
  $tabla
}

function Set-VariablesTofu {
  $s = Get-Secretos
  if (-not $env:ARM_SUBSCRIPTION_ID) {
    $env:ARM_SUBSCRIPTION_ID = (& az account show --query id -o tsv)
    if (-not $env:ARM_SUBSCRIPTION_ID) { throw 'No hay sesión de Azure. Ejecuta: az login' }
  }
  # "az account show" no detecta que el MFA venció. El proveedor azurerm pide un token de Microsoft Graph
  # (y no solo el de administración): si ese no se puede obtener, se falla aquí y no a la mitad.
  & az account get-access-token --resource-type ms-graph --query expiresOn -o tsv *> $null
  if ($LASTEXITCODE -ne 0) {
    $tenant = (& az account show --query tenantId -o tsv)
    throw "La sesión de Azure expiró (la política exige renovar MFA). Ejecuta:`n  az logout`n  az login --tenant $tenant --scope https://graph.microsoft.com/.default"
  }
  # Solo la IP pública actual del laboratorio puede abrir el túnel WireGuard
  $env:TF_VAR_ip_publica_lab = (Invoke-RestMethod -Uri 'https://api.ipify.org' -TimeoutSec 20).Trim()
  $env:TF_VAR_region            = $env:NEXO_AZ_REGION
  $env:TF_VAR_tamano_vm         = $env:NEXO_AZ_VM_SIZE
  $env:TF_VAR_prefijo           = $env:NEXO_PREFIJO
  $env:TF_VAR_acme_email        = $env:NEXO_ACME_EMAIL
  $env:TF_VAR_portal_db_password   = $s['secreto_portal_db']
  $env:TF_VAR_respaldo_db_password = $s['secreto_respaldo_db']
  $env:TF_VAR_kc_cliente_portal    = $s['secreto_kc_cliente_portal']
  $env:TF_VAR_flask_secret         = $s['secreto_portal_flask']
  $env:TF_VAR_llave_ssh_publica    = (Get-Content (Join-Path $Secretos 'lab_ed25519.pub') -Raw).Trim()
  $env:TF_VAR_ruta_secretos        = $Secretos
}

function Invoke-Nube([string]$Modo = 'apply') {
  Set-VariablesTofu
  $tofu = Join-Path $Raiz 'tofu'
  Invoke-Comando tofu @('init', '-input=false', '-upgrade=false') $tofu
  if ($Modo -eq 'destroy') {
    Invoke-Comando tofu @('destroy', '-auto-approve', '-input=false') $tofu
  } else {
    Invoke-Comando tofu @('apply', '-auto-approve', '-input=false') $tofu
  }
}

function Remove-NetworkWatcher {
  # Azure crea por su cuenta "NetworkWatcher_<region>" en el grupo NetworkWatcherRG al crear la primera
  # red virtual de la región. No viene de OpenTofu, así que `tofu destroy` no lo borra: se elimina aquí.
  $region = $env:NEXO_AZ_REGION
  $ids = & az network watcher list --query "[?location=='$region'].id" -o tsv
  foreach ($id in ($ids | Where-Object { $_ })) {
    Write-Host "    Borrando $($id.Split('/')[-1]) (creado automáticamente por Azure)"
    Invoke-Comando az @('resource', 'delete', '--ids', $id)
  }
  if ((& az group exists --name NetworkWatcherRG) -eq 'true') {
    $resto = (& az resource list --resource-group NetworkWatcherRG --query '[].id' -o tsv | Where-Object { $_ } | Measure-Object).Count
    if ($resto -eq 0) { Invoke-Comando az @('group', 'delete', '--name', 'NetworkWatcherRG', '--yes') }
    else { Write-Host "    NetworkWatcherRG conserva $resto recurso(s) de otras regiones: no se toca" -ForegroundColor Yellow }
  }
}

function Write-EvidenciaDestruccion {
  # Deja constancia, generada por el propio código, de que no queda nada del proyecto en Azure ni en VMware.
  $dir = Join-Path $Raiz 'docs\evidencia'
  New-Item -ItemType Directory -Force -Path $dir | Out-Null
  $archivo = Join-Path $dir ('destruccion-{0:yyyyMMdd-HHmmss}.md' -f (Get-Date))
  $grupo = (& az group exists --name rg-nexo-sierraverde)
  $watcher = (& az group exists --name NetworkWatcherRG)
  $etiquetados = (& az resource list --tag proyecto=nexo-como-codigo --query '[].id' -o tsv | Where-Object { $_ } | Measure-Object).Count
  $grupos = (& az group list --query '[].name' -o tsv) -join ', '
  $estado = (& tofu -chdir="$(Join-Path $Raiz 'tofu')" state list 2>$null | Measure-Object).Count
  $vms = (& vagrant status --machine-readable | Select-String ',state,' | ForEach-Object { ($_ -split ',')[1] + ': ' + ($_ -split ',')[3] }) -join ' · '
  $ok = ($grupo -eq 'false') -and ($watcher -eq 'false') -and ($etiquetados -eq 0) -and ($estado -eq 0)
  @"
# Evidencia de destrucción — $('{0:yyyy-MM-dd HH:mm:ss}' -f (Get-Date))

Generada automáticamente por ``.\nexo.ps1 down`` al terminar.

| Comprobación | Comando | Resultado |
|---|---|---|
| Grupo de recursos del proyecto | ``az group exists --name rg-nexo-sierraverde`` | ``$grupo`` |
| Grupo creado automáticamente por Azure | ``az group exists --name NetworkWatcherRG`` | ``$watcher`` |
| Recursos con la etiqueta del proyecto | ``az resource list --tag proyecto=nexo-como-codigo`` | ``$etiquetados`` |
| Grupos de recursos que quedan en la suscripción | ``az group list`` | $(if ($grupos) { $grupos } else { '_(ninguno)_' }) |
| Recursos en el estado de OpenTofu | ``tofu state list`` | ``$estado`` |
| VM del laboratorio | ``vagrant status`` | $vms |

**Resultado: $(if ($ok) { 'no queda ningún recurso del proyecto en la nube.' } else { 'REVISAR: quedan recursos.' })**
"@ | Set-Content -Path $archivo -Encoding utf8
  Write-Host "    Evidencia: $archivo" -ForegroundColor Green
  if (-not $ok) { throw "La destrucción no quedó completa; revisa $archivo" }
}

function Invoke-Lab([string[]]$Maquinas = @()) {
  Invoke-Comando vagrant (@('up', '--no-provision') + $Maquinas)
  $linux = if ($Maquinas.Count) { $Maquinas | Where-Object { $_ -ne 'cor-win01' } } else { @('xal-dc01', 'coa-srv01', 'hua-mon01') }
  foreach ($m in $linux) { Invoke-Comando vagrant @('provision', $m, '--provision-with', 'red-linux,llave-lab') }
  if (-not $Maquinas.Count -or $Maquinas -contains 'cor-win01') {
    Invoke-Comando vagrant @('provision', 'cor-win01', '--provision-with', 'red-windows')
  }
}

function Invoke-Ansible([string]$Playbook = 'site.yml', [string[]]$Extra = @()) {
  $cmd = "bash /vagrant/scripts/ejecutar-ansible.sh $Playbook $($Extra -join ' ')"
  Invoke-Comando vagrant @('provision', 'hua-mon01', '--provision-with', 'controlador')
  Invoke-Comando vagrant @('ssh', 'hua-mon01', '-c', $cmd)
}

function Measure-Paso([string]$Nombre, [scriptblock]$Bloque) {
  $reloj = [System.Diagnostics.Stopwatch]::StartNew()
  & $Bloque
  $reloj.Stop()
  $linea = '{0:u}  {1,-28} {2:hh\:mm\:ss}' -f (Get-Date), $Nombre, $reloj.Elapsed
  Add-Content -Path (Join-Path $Logs 'tiempos.log') -Value $linea
  Write-Host "    [$Nombre] $($reloj.Elapsed.ToString('hh\:mm\:ss'))" -ForegroundColor Green
}

Import-DotEnv
$transcript = Join-Path $Logs ("{0}-{1:yyyyMMdd-HHmmss}.log" -f $Accion, (Get-Date))
Start-Transcript -Path $transcript -UseMinimalHeader | Out-Null

try {
  switch ($Accion) {
    'up' {
      Measure-Paso 'total-up' {
        Initialize-Secretos
        Write-Paso '1/4 Nube pública (OpenTofu)';        Measure-Paso 'nube'        { Invoke-Nube }
        Write-Paso '2/4 VM del laboratorio (Vagrant)';   Measure-Paso 'laboratorio' { Invoke-Lab }
        Write-Paso '3/4 Configuración (Ansible)';        Measure-Paso 'configuracion' { Invoke-Ansible 'site.yml' }
        Write-Paso '4/4 Validación';                     Measure-Paso 'validacion'  { Invoke-Ansible 'validar.yml' }
      }
    }
    'down' {
      Measure-Paso 'total-down' {
        Write-Paso 'Destruyendo recursos de nube'; Invoke-Nube 'destroy'
        Write-Paso 'Borrando el Network Watcher que Azure crea solo'; Remove-NetworkWatcher
        Write-Paso 'Destruyendo VM del laboratorio'; Invoke-Comando vagrant @('destroy', '-f')
      }
      Write-Paso 'Evidencia de destrucción'; Write-EvidenciaDestruccion
    }
    'nube'         { Initialize-Secretos; Measure-Paso 'nube' { Invoke-Nube } }
    'lab'          { Initialize-Secretos; Measure-Paso 'laboratorio' { Invoke-Lab @($Objetivo -split ',' | Where-Object { $_ }) } }
    'configurar'   { Measure-Paso 'configuracion' { Invoke-Ansible 'site.yml' } }
    'validar'      { Invoke-Ansible 'validar.yml' }
    'idempotencia' {
      Measure-Paso 'idempotencia' { Invoke-Comando vagrant @('ssh', 'hua-mon01', '-c', 'bash /vagrant/scripts/verificar-idempotencia.sh') }
    }
    'reconstruir' {
      if (-not $Objetivo) { throw 'Indica la VM: .\nexo.ps1 reconstruir coa-srv01' }
      Measure-Paso "reconstruir-$Objetivo" {
        if ($Objetivo -eq 'nube') {
          Invoke-Nube
        } else {
          Invoke-Comando vagrant @('destroy', '-f', $Objetivo)
          Invoke-Comando vagrant @('up', '--no-provision', $Objetivo)
          $aprov = if ($Objetivo -eq 'cor-win01') { 'red-windows' } else { 'red-linux,llave-lab' }
          Invoke-Comando vagrant @('provision', $Objetivo, '--provision-with', $aprov)
        }
        Invoke-Ansible 'site.yml'
      }
    }
    # gitleaks y k6 corren en contenedores dentro de hua-mon01 (el anfitrión no necesita Docker Desktop/WSL)
    'secretos' {
      Invoke-Comando vagrant @('ssh', 'hua-mon01', '-c',
        'sudo docker run --rm -v /vagrant:/repo:ro zricethezav/gitleaks:v8.21.2 detect --source /repo --redact -v')
    }
    'carga' {
      Invoke-Comando vagrant @('ssh', 'hua-mon01', '-c', 'bash /vagrant/scripts/prueba-carga.sh')
    }
    'estado' {
      & vagrant status
      & tofu -chdir="$(Join-Path $Raiz 'tofu')" output
    }
  }
} finally {
  Stop-Transcript | Out-Null
}
