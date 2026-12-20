# Topología 1-1: gateway 1 · notification 1

Corrida del 2026-12-19 en Azure Container Apps (environment `dns-student-env`, Central US). Balanceo gateway →
notification con `lb://notification-service` (Spring Cloud LoadBalancer + Eureka). Cada petición genera un PDF
y envía el correo por SMTP a Mailpit antes de responder. Remitente: `prueba-springcloud@gmail.com`.

## Configuración

| App | Réplicas | Recursos | Imagen |
|---|---|---|---|
| gateway-spring-cloud | 1 fija (`min=max=1`) | 0,5 vCPU · 1 GiB | `api-gateway-service-spring-cloud:1.0` |
| notification-spring-cloud | 1 fija (`min=max=1`) | 0,5 vCPU · 1 GiB | `notification-service-spring-cloud:1.0` |
| discovery-spring-cloud (Eureka) | 1 | 0,5 vCPU · 1 GiB | `discovery-service-spring-cloud:1.0` |
| config-spring-cloud | 1 | 0,5 vCPU · 1 GiB | `config-service-spring-cloud:1.0` |
| mailpit (compartido) | 1 | 0,25 vCPU | `axllent/mailpit`, `MP_MAX_MESSAGES=30000` |

Escalado: [`escalado-1-1.txt`](escalado-1-1.txt) (salida de `./azure/scale.sh 1-1`) y su captura [`capturas/escalado-1-1.png`](capturas/escalado-1-1.png).

## Resultados

Percentiles sobre el `elapsed` de las muestras `POST /api/notifications` del CSV de JMeter. *Total* va del primer
POST al último correo en Mailpit (lo mide `run-escalon.sh`).

| Escalón | threads × loops | Duración carga | Throughput | Mediana | p90 | p95 | p99 | Máx | Códigos HTTP | Correos | Drenaje | Total |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| 500 | 10 × 50 | 26.5 s | 18.9 req/s | 117 ms | 163 ms | 219 ms | 392 ms | 753 ms | 200: 500 | 500 / 500 | 1 s | 35 s |
| 2000 | 20 × 100 | 55.8 s | 35.8 req/s | 115 ms | 160 ms | 204 ms | 451 ms | 910 ms | 200: 2000 | 2.000 / 2.000 | 1 s | 64 s |
| 5000 | 25 × 200 | 91.4 s | 54.7 req/s | 112 ms | 165 ms | 184 ms | 260 ms | 487 ms | 200: 5000 | 5.000 / 5.000 | 1 s | 98 s |
| 20000 | 40 × 500 | 209.2 s | 95.6 req/s | 131 ms | 204 ms | 238 ms | 336 ms | 697 ms | 200: 20000 | 20.000 / 20.000 | 0 s | 217 s |

## Reparto entre réplicas (campo `instance` de cada respuesta)

- **500:** 0000001-58d8d4c4d7-dmxsr 500 (100,0 %)
- **2000:** 0000001-58d8d4c4d7-dmxsr 2000 (100,0 %)
- **5000:** 0000001-58d8d4c4d7-dmxsr 5000 (100,0 %)
- **20000:** 0000001-58d8d4c4d7-dmxsr 20000 (100,0 %)

## Archivos por escalón

En cada carpeta `<total>/`:

- `<num>-<total>-1-1-<fecha>.csv`: el CSV de JMeter (una fila por petición).
- `<num>-<total>-1-1-<fecha>.xlsx`: el mismo CSV en Excel, con hojas Resumen (métricas y tiempos), Por segundo,
  Réplicas, Peticiones (JMeter), Logs y Capturas.
- `results.jtl` y `report/index.html`: crudo y reporte HTML de JMeter.
- `consola-run-escalon.txt`: salida completa de `run-escalon.sh` en Git Bash.
- `distribucion-instancias.txt`: peticiones atendidas por cada réplica.
- `logs-azure/`: log de consola de cada réplica de gateway y notification, y de Eureka, tal como lo da `az containerapp logs show`.
- `capturas/`: consola de Git Bash al terminar, Mailpit y el reporte de JMeter.

- [500](500/) · Excel: [`01-500-1-1-20261219-182122.xlsx`](500/01-500-1-1-20261219-182122.xlsx) · [reporte](500/report/index.html) · [Mailpit](500/capturas/mailpit.png) · [consola](500/capturas/consola-gitbash.png)
- [2000](2000/) · Excel: [`02-2000-1-1-20261219-182350.xlsx`](2000/02-2000-1-1-20261219-182350.xlsx) · [reporte](2000/report/index.html) · [Mailpit](2000/capturas/mailpit.png) · [consola](2000/capturas/consola-gitbash.png)
- [5000](5000/) · Excel: [`03-5000-1-1-20261219-182620.xlsx`](5000/03-5000-1-1-20261219-182620.xlsx) · [reporte](5000/report/index.html) · [Mailpit](5000/capturas/mailpit.png) · [consola](5000/capturas/consola-gitbash.png)
- [20000](20000/) · Excel: [`04-20000-1-1-20261219-182848.xlsx`](20000/04-20000-1-1-20261219-182848.xlsx) · [reporte](20000/report/index.html) · [Mailpit](20000/capturas/mailpit.png) · [consola](20000/capturas/consola-gitbash.png)

## Cómo se corrió

```bash
./azure/scale.sh 1-1
cd docs/jmeter/escalera
ENV_FILE=azure.env ./run-escalon.sh 1-1 01-500-send-notification.jmx
ENV_FILE=azure.env ./run-escalon.sh 1-1 02-2000-send-notification.jmx
ENV_FILE=azure.env ./run-escalon.sh 1-1 03-5000-send-notification.jmx
ENV_FILE=azure.env ./run-escalon.sh 1-1 04-20000-send-notification.jmx
```

Resumen de todas las topologías: [`../README.md`](../README.md) y [`../escalera.csv`](../escalera.csv).
