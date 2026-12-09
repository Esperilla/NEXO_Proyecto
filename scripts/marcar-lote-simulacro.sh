#!/usr/bin/env bash
# Prepara un simulacro de pérdida de la nube: inserta un lote marcador y fuerza un respaldo a Blob.
# Tras reconstruir la VM, el lote debe aparecer de nuevo (prueba de restauración desde Blob).
# Se ejecuta en hua-mon01: bash /vagrant/scripts/marcar-lote-simulacro.sh [CODIGO]
codigo=${1:-SV-SIMULACRO-01}
ssh -i ~/.ssh/lab_ed25519 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=10 \
  nexoadmin@10.10.200.1 bash -s -- "$codigo" <<'EOF' 2>&1 | grep -v '^Warning'
set -e
cd /opt/portal
sudo docker compose exec -T db psql -U portal -d trazabilidad -c \
  "INSERT INTO lotes (codigo, producto, origen, fecha_cosecha, estado, creado_por)
   VALUES ('$1', 'Café pergamino', 'Coatepec', CURRENT_DATE, 'Liberado', 'simulacro')
   ON CONFLICT (codigo) DO NOTHING;" </dev/null
sudo /usr/local/bin/nexo-respaldo-blob </dev/null
echo "Lotes antes del desastre: $(sudo docker compose exec -T db psql -U portal -d trazabilidad -tAc 'select count(*) from lotes' </dev/null)"
EOF
