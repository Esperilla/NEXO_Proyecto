#!/usr/bin/env bash
# Evidencia U8: una segunda ejecución de site.yml no debe producir cambios.
set -uo pipefail
log=/tmp/idempotencia-$(date +%Y%m%d-%H%M%S).log
bash /vagrant/scripts/ejecutar-ansible.sh site.yml | tee "$log"
echo
echo "===== RESUMEN DE IDEMPOTENCIA ====="
grep -E '^[a-z0-9-]+ +: ok=' "$log" | sed 's/\x1b\[[0-9;]*m//g'
if sed 's/\x1b\[[0-9;]*m//g' "$log" | grep -qE 'changed=[1-9]|failed=[1-9]|unreachable=[1-9]'; then
  echo "RESULTADO: NO idempotente (hay cambios o fallas)"; exit 1
fi
echo "RESULTADO: idempotente (changed=0 en todos los nodos)"
