#!/usr/bin/env bash
# Respaldo de la BD de trazabilidad hacia Azure Blob Storage.
# Se autentica con la identidad administrada de la VM: no hay llaves ni tokens guardados.
set -euo pipefail
source /opt/portal/blob.env   # CUENTA y CONTENEDOR (no son secretos)
token=$(curl -sf -H Metadata:true \
  "http://169.254.169.254/metadata/identity/oauth2/token?api-version=2018-02-01&resource=https%3A%2F%2Fstorage.azure.com%2F" | jq -r .access_token)
archivo=/tmp/trazabilidad.dump
docker compose -f /opt/portal/compose.yml exec -T db pg_dump -U portal -d trazabilidad -Fc > "$archivo"
for nombre in "trazabilidad-$(date +%Y%m%d-%H%M%S).dump" "ultimo.dump"; do
  curl -sf -X PUT -T "$archivo" \
    -H "Authorization: Bearer $token" -H "x-ms-version: 2021-08-06" -H "x-ms-blob-type: BlockBlob" \
    "https://${CUENTA}.blob.core.windows.net/${CONTENEDOR}/${nombre}"
done
rm -f "$archivo"
echo "$(date -Is) respaldo en Blob OK"
