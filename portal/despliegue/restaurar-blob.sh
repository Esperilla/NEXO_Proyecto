#!/usr/bin/env bash
# Restaura ultimo.dump desde Azure Blob en la BD del portal (identidad administrada, sin secretos).
# Reintenta porque el permiso de una identidad recién creada tarda unos minutos en propagarse.
set -euo pipefail
source /opt/portal/blob.env
url="https://${CUENTA}.blob.core.windows.net/${CONTENEDOR}/ultimo.dump"
for intento in $(seq 1 12); do
  token=$(curl -sf -H Metadata:true \
    "http://169.254.169.254/metadata/identity/oauth2/token?api-version=2018-02-01&resource=https%3A%2F%2Fstorage.azure.com%2F" | jq -r .access_token || true)
  codigo=$(curl -s -o /tmp/ultimo.dump -w '%{http_code}' -H "Authorization: Bearer ${token}" -H "x-ms-version: 2021-08-06" "$url" || true)
  [ "$codigo" = "200" ] && break
  [ "$codigo" = "404" ] && { echo "No hay respaldo previo en Blob"; exit 1; }
  echo "Intento $intento: HTTP $codigo, reintentando en 30 s"; sleep 30
done
[ "$codigo" = "200" ] || exit 1
cd /opt/portal
docker compose cp /tmp/ultimo.dump db:/tmp/r.dump
docker compose exec -T db pg_restore -U portal -d trazabilidad --no-owner --no-privileges /tmp/r.dump
echo "$(date -Is) restauración desde Blob OK"
