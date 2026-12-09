// Prueba de carga (U2) contra el portal de trazabilidad con k6.
// Escenario: clientes que consultan lotes desde el QR del empaque (ruta pública /consulta).
// Rampa escalonada para encontrar el umbral de capacidad: 10 -> 25 -> 50 -> 100 -> 150 -> 200 usuarios.
// Cada escalón dura 1 minuto (15 s de subida + 45 s sostenidos) para medirlo por separado.
// Uso: .\nexo.ps1 carga   (resultados en loadtest/resultados/<fecha>/, informe con scripts/informe-rendimiento.py)
import http from 'k6/http';
import { check, sleep } from 'k6';

const URL = __ENV.PORTAL_URL;
const NIVELES = [10, 25, 50, 100, 150, 200];

const etapas = [];
for (const n of NIVELES) {
  etapas.push({ duration: '15s', target: n });
  etapas.push({ duration: '45s', target: n });
}
etapas.push({ duration: '15s', target: 0 });

export const options = {
  scenarios: {
    escalonado: { executor: 'ramping-vus', startVUs: 0, stages: etapas, gracefulRampDown: '10s' },
  },
  // Objetivo de servicio (SLO): 95% de respuestas en menos de 800 ms y menos de 1% de errores.
  // abortOnFail=false: se deja correr toda la rampa aunque se rompa el SLO, para ver dónde se rompe.
  thresholds: {
    http_req_duration: [{ threshold: 'p(95)<800', abortOnFail: false }],
    http_req_failed: [{ threshold: 'rate<0.01', abortOnFail: false }],
  },
};

export default function () {
  const n = Math.floor(Math.random() * 200) + 1;
  const codigo = `SV-2026-${String(n).padStart(4, '0')}`;
  const r = http.get(`${URL}/consulta?codigo=${codigo}`, { tags: { ruta: 'consulta' }, timeout: '30s' });
  check(r, { 'estado 200': (x) => x.status === 200 });
  if (Math.random() < 0.1) {
    const s = http.get(`${URL}/salud`, { tags: { ruta: 'salud' } });
    check(s, { 'salud ok': (x) => x.status === 200 });
  }
  sleep(0.5);
}
