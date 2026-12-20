# Topología 3-6: gateway 3 · notification 6

Corrida del 2026-12-19 en Azure Container Apps (environment `dns-student-env`, Central US). Balanceo gateway →
notification con `lb://notification-service` (Spring Cloud LoadBalancer + Eureka). Cada petición genera un PDF
y envía el correo por SMTP a Mailpit antes de responder. Remitente: `prueba-springcloud@gmail.com`.

## Configuración

| App | Réplicas | Recursos | Imagen |
|---|---|---|---|
| gateway-spring-cloud | 3 fija (`min=max=3`) | 0,5 vCPU · 1 GiB | `api-gateway-service-spring-cloud:1.0` |
| notification-spring-cloud | 6 fija (`min=max=6`) | 0,5 vCPU · 1 GiB | `notification-service-spring-cloud:1.0` |
| discovery-spring-cloud (Eureka) | 1 | 0,5 vCPU · 1 GiB | `discovery-service-spring-cloud:1.0` |
| config-spring-cloud | 1 | 0,5 vCPU · 1 GiB | `config-service-spring-cloud:1.0` |
| mailpit (compartido) | 1 | 0,25 vCPU | `axllent/mailpit`, `MP_MAX_MESSAGES=30000` |

Escalado: [`escalado-3-6.txt`](escalado-3-6.txt) (salida de `./azure/scale.sh 3-6`) y su captura [`capturas/escalado-3-6.png`](capturas/escalado-3-6.png).

## Resultados

Percentiles sobre el `elapsed` de las muestras `POST /api/notifications` del CSV de JMeter. *Total* va del primer
POST al último correo en Mailpit (lo mide `run-escalon.sh`).

| Escalón | threads × loops | Duración carga | Throughput | Mediana | p90 | p95 | p99 | Máx | Códigos HTTP | Correos | Drenaje | Total |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| 500 | 10 × 50 | 26.4 s | 19.0 req/s | 113 ms | 126 ms | 136 ms | 317 ms | 375 ms | 200: 500 | 500 / 500 | 1 s | 34 s |
| 2000 | 20 × 100 | 54.6 s | 36.6 req/s | 118 ms | 135 ms | 153 ms | 366 ms | 488 ms | 200: 2000 | 2.000 / 2.000 | 1 s | 61 s |
| 5000 | 25 × 200 | 91.6 s | 54.6 req/s | 114 ms | 134 ms | 147 ms | 202 ms | 594 ms | 200: 5000 | 5.000 / 5.000 | 1 s | 98 s |
| 20000 | 40 × 500 | 212.0 s | 94.3 req/s | 131 ms | 197 ms | 234 ms | 341 ms | 1351 ms | 200: 20000 | 20.000 / 20.000 | 1 s | 220 s |

## Reparto entre réplicas (campo `instance` de cada respuesta)

- **500:** 0000003-8966b8dc8-bkhcb 84 (16,8 %) · 0000003-8966b8dc8-grc8f 84 (16,8 %) · 0000003-8966b8dc8-vnfzr 84 (16,8 %) · 0000003-8966b8dc8-lh954 84 (16,8 %) · 0000003-8966b8dc8-r7s7v 84 (16,8 %) · 0000003-8966b8dc8-867nv 80 (16,0 %)
- **2000:** 0000003-8966b8dc8-grc8f 335 (16,8 %) · 0000003-8966b8dc8-lh954 335 (16,8 %) · 0000003-8966b8dc8-vnfzr 334 (16,7 %) · 0000003-8966b8dc8-bkhcb 333 (16,6 %) · 0000003-8966b8dc8-867nv 333 (16,6 %) · 0000003-8966b8dc8-r7s7v 330 (16,5 %)
- **5000:** 0000003-8966b8dc8-bkhcb 837 (16,7 %) · 0000003-8966b8dc8-grc8f 835 (16,7 %) · 0000003-8966b8dc8-vnfzr 833 (16,7 %) · 0000003-8966b8dc8-lh954 833 (16,7 %) · 0000003-8966b8dc8-r7s7v 832 (16,6 %) · 0000003-8966b8dc8-867nv 830 (16,6 %)
- **20000:** 0000003-8966b8dc8-867nv 3336 (16,7 %) · 0000003-8966b8dc8-bkhcb 3335 (16,7 %) · 0000003-8966b8dc8-r7s7v 3334 (16,7 %) · 0000003-8966b8dc8-grc8f 3333 (16,7 %) · 0000003-8966b8dc8-vnfzr 3331 (16,7 %) · 0000003-8966b8dc8-lh954 3331 (16,7 %)

## Archivos por escalón

En cada carpeta `<total>/`:

- `<num>-<total>-3-6-<fecha>.csv`: el CSV de JMeter (una fila por petición).
- `<num>-<total>-3-6-<fecha>.xlsx`: el mismo CSV en Excel, con hojas Resumen (métricas y tiempos), Por segundo,
  Réplicas, Peticiones (JMeter), Logs y Capturas.
- `results.jtl` y `report/index.html`: crudo y reporte HTML de JMeter.
- `consola-run-escalon.txt`: salida completa de `run-escalon.sh` en Git Bash.
- `distribucion-instancias.txt`: peticiones atendidas por cada réplica.
- `logs-azure/`: log de consola de cada réplica de gateway y notification, y de Eureka, tal como lo da `az containerapp logs show`.
- `capturas/`: consola de Git Bash al terminar, Mailpit y el reporte de JMeter.

- [500](500/) · Excel: [`01-500-3-6-20261219-190216.xlsx`](500/01-500-3-6-20261219-190216.xlsx) · [reporte](500/report/index.html) · [Mailpit](500/capturas/mailpit.png) · [consola](500/capturas/consola-gitbash.png)
- [2000](2000/) · Excel: [`02-2000-3-6-20261219-185042.xlsx`](2000/02-2000-3-6-20261219-185042.xlsx) · [reporte](2000/report/index.html) · [Mailpit](2000/capturas/mailpit.png) · [consola](2000/capturas/consola-gitbash.png)
- [5000](5000/) · Excel: [`03-5000-3-6-20261219-185305.xlsx`](5000/03-5000-3-6-20261219-185305.xlsx) · [reporte](5000/report/index.html) · [Mailpit](5000/capturas/mailpit.png) · [consola](5000/capturas/consola-gitbash.png)
- [20000](20000/) · Excel: [`04-20000-3-6-20261219-185611.xlsx`](20000/04-20000-3-6-20261219-185611.xlsx) · [reporte](20000/report/index.html) · [Mailpit](20000/capturas/mailpit.png) · [consola](20000/capturas/consola-gitbash.png)

## Corrida descartada del escalón 500

La primera corrida de 500 en 3-6 tuvo **9 respuestas HTTP 500** (491/500 correos). Quedó como evidencia en
[`500-corrida-1-replicas-fantasma/`](500-corrida-1-replicas-fantasma/README.md) y el escalón se repitió.

## Cómo se corrió

```bash
./azure/scale.sh 3-6
cd docs/jmeter/escalera
ENV_FILE=azure.env ./run-escalon.sh 3-6 01-500-send-notification.jmx
ENV_FILE=azure.env ./run-escalon.sh 3-6 02-2000-send-notification.jmx
ENV_FILE=azure.env ./run-escalon.sh 3-6 03-5000-send-notification.jmx
ENV_FILE=azure.env ./run-escalon.sh 3-6 04-20000-send-notification.jmx
```

Resumen de todas las topologías: [`../README.md`](../README.md) y [`../escalera.csv`](../escalera.csv).
