#!/usr/bin/env bash
# Prueba de carga k6 contra el portal (se ejecuta en hua-mon01; sale a internet como un cliente real).
# Deja en loadtest/resultados/<sello>/: resumen.json (k6), metricas.csv.gz (serie de tiempo), salida.txt y ventana.txt
set -euo pipefail
url=$(jq -r .url_portal /vagrant/.secrets/nube.json)
sello=$(date +%Y%m%d-%H%M%S)
tmp=/tmp/k6/$sello
mkdir -p "$tmp"
inicio=$(date +%s)
echo "Inicio: $(date -Is)  URL: $url"
# --user: k6 corre como uid 12345 en su imagen y no podría escribir en la carpeta de salida
sudo docker run --rm --user "$(id -u):$(id -g)" -e PORTAL_URL="$url" -v /vagrant/loadtest:/scripts:ro -v "$tmp":/out \
  grafana/k6:0.54.0 run --summary-export /out/resumen.json --out csv=/out/metricas.csv /scripts/carga.js | tee "$tmp/salida.txt"
fin=$(date +%s)
echo "Fin: $(date -Is)"
printf 'inicio=%s\nfin=%s\nurl=%s\n' "$inicio" "$fin" "$url" > "$tmp/ventana.txt"
gzip -f "$tmp/metricas.csv"
mkdir -p /vagrant/loadtest/resultados/"$sello"
cp "$tmp"/* /vagrant/loadtest/resultados/"$sello"/
echo "Resultados en loadtest/resultados/$sello (ventana para cruzar con Zabbix: $inicio - $fin)"
