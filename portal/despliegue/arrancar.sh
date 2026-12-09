#!/usr/bin/env bash
# Arranque del portal en la nube. Si la base de datos está vacía (VM recién reconstruida),
# primero intenta restaurar el último respaldo desde Azure Blob.
set -euo pipefail
cd /opt/portal
docker compose up -d db
until docker compose exec -T db pg_isready -U portal -d trazabilidad >/dev/null 2>&1; do sleep 2; done
sleep 2
vacia=$(docker compose exec -T db psql -U portal -d trazabilidad -tAc "select to_regclass('public.lotes') is null")
if [ "$vacia" = "t" ]; then
  /usr/local/bin/nexo-restaurar-blob || echo "Sin respaldo en Blob: el portal se inicia con datos de ejemplo"
fi
docker compose up -d --build
