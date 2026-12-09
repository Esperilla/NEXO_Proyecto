#!/usr/bin/env bash
# Diagnóstico de la VM del portal en Azure. Se ejecuta en hua-mon01 y entra por el túnel WireGuard
# (la VM no tiene SSH expuesto a internet). Uso: bash /vagrant/scripts/diagnostico-nube.sh [detalle]
ssh -i ~/.ssh/lab_ed25519 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=10 \
  nexoadmin@10.10.200.1 bash -s -- "${1:-}" <<'EOF' 2>&1 | grep -v '^Warning'
echo "== servicios";   systemctl is-active zabbix-agent2 wg-quick@wg0 docker </dev/null
echo "== cloud-init";  cloud-init status </dev/null
echo "== contenedores"; sudo docker ps --format '{{.Names}}  {{.Status}}' </dev/null
echo "== memoria";     free -m | sed -n 2,3p
echo "== respaldos a Blob"; sudo tail -3 /var/log/nexo-respaldo.log 2>/dev/null
echo "== agente zabbix"; sudo tail -4 /var/log/zabbix/zabbix_agent2.log 2>/dev/null
if [ "$1" = "detalle" ]; then
  echo "== journal zabbix-agent"; sudo journalctl -u zabbix-agent2 -b --no-pager </dev/null | tail -8
  echo "== errores de cloud-init"; sudo grep -iE 'fail|error|warn' /var/log/cloud-init-output.log | tail -10
  echo "== paquete";     dpkg -l zabbix-agent2 2>/dev/null | tail -1; ls -la /run/zabbix /var/log/zabbix 2>&1 | head -6
fi
EOF
