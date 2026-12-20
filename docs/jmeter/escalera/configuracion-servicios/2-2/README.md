# Topología 2-2: gateway 2 · notification 2

Corrida del 2026-12-19 en Azure Container Apps (environment `dns-student-env`, Central US). Balanceo gateway →
notification con `lb://notification-service` (Spring Cloud LoadBalancer + Eureka). Cada petición genera un PDF
y envía el correo por SMTP a Mailpit antes de responder. Remitente: `prueba-springcloud@gmail.com`.

## Configuración

| App | Réplicas | Recursos | Imagen |
|---|---|---|---|
| gateway-spring-cloud | 2 fija (`min=max=2`) | 0,5 vCPU · 1 GiB | `api-gateway-service-spring-cloud:1.0` |
| notification-spring-cloud | 2 fija (`min=max=2`) | 0,5 vCPU · 1 GiB | `notification-service-spring-cloud:1.0` |
| discovery-spring-cloud (Eureka) | 1 | 0,5 vCPU · 1 GiB | `discovery-service-spring-cloud:1.0` |
| config-spring-cloud | 1 | 0,5 vCPU · 1 GiB | `config-service-spring-cloud:1.0` |
| mailpit (compartido) | 1 | 0,25 vCPU | `axllent/mailpit`, `MP_MAX_MESSAGES=30000` |

Escalado: [`escalado-2-2.txt`](escalado-2-2.txt) (salida de `./azure/scale.sh 2-2`) y su captura [`capturas/escalado-2-2.png`](capturas/escalado-2-2.png).

## Resultados

Percentiles sobre el `elapsed` de las muestras `POST /api/notifications` del CSV de JMeter. *Total* va del primer
POST al último correo en Mailpit (lo mide `run-escalon.sh`).

| Escalón | threads × loops | Duración carga | Throughput | Mediana | p90 | p95 | p99 | Máx | Códigos HTTP | Correos | Drenaje | Total |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| 500 | 10 × 50 | 27.1 s | 18.4 req/s | 122 ms | 150 ms | 184 ms | 370 ms | 435 ms | 200: 500 | 500 / 500 | 0 s | 33 s |
| 2000 | 20 × 100 | 55.3 s | 36.2 req/s | 117 ms | 163 ms | 210 ms | 370 ms | 505 ms | 200: 2000 | 2.000 / 2.000 | 1 s | 62 s |
| 5000 | 25 × 200 | 97.1 s | 51.5 req/s | 114 ms | 161 ms | 197 ms | 606 ms | 1196 ms | 200: 5000 | 5.000 / 5.000 | 1 s | 104 s |
| 20000 | 40 × 500 | 213.2 s | 93.8 req/s | 133 ms | 224 ms | 267 ms | 386 ms | 1086 ms | 200: 20000 | 20.000 / 20.000 | 1 s | 221 s |

## Reparto entre réplicas (campo `instance` de cada respuesta)

- **500:** 0000002-7594f49b49-87kq8 251 (50,2 %) · 0000002-7594f49b49-mbvr5 249 (49,8 %)
- **2000:** 0000002-7594f49b49-87kq8 1001 (50,0 %) · 0000002-7594f49b49-mbvr5 999 (50,0 %)
- **5000:** 0000002-7594f49b49-87kq8 2500 (50,0 %) · 0000002-7594f49b49-mbvr5 2500 (50,0 %)
- **20000:** 0000002-7594f49b49-mbvr5 10001 (50,0 %) · 0000002-7594f49b49-87kq8 9999 (50,0 %)

## Archivos por escalón

En cada carpeta `<total>/`:

- `<num>-<total>-2-2-<fecha>.csv`: el CSV de JMeter (una fila por petición).
- `<num>-<total>-2-2-<fecha>.xlsx`: el mismo CSV en Excel, con hojas Resumen (métricas y tiempos), Por segundo,
  Réplicas, Peticiones (JMeter), Logs y Capturas.
- `results.jtl` y `report/index.html`: crudo y reporte HTML de JMeter.
- `consola-run-escalon.txt`: salida completa de `run-escalon.sh` en Git Bash.
- `distribucion-instancias.txt`: peticiones atendidas por cada réplica.
- `logs-azure/`: log de consola de cada réplica de gateway y notification, y de Eureka, tal como lo da `az containerapp logs show`.
- `capturas/`: consola de Git Bash al terminar, Mailpit y el reporte de JMeter.

- [500](500/) · Excel: [`01-500-2-2-20261219-183530.xlsx`](500/01-500-2-2-20261219-183530.xlsx) · [reporte](500/report/index.html) · [Mailpit](500/capturas/mailpit.png) · [consola](500/capturas/consola-gitbash.png)
- [2000](2000/) · Excel: [`02-2000-2-2-20261219-183701.xlsx`](2000/02-2000-2-2-20261219-183701.xlsx) · [reporte](2000/report/index.html) · [Mailpit](2000/capturas/mailpit.png) · [consola](2000/capturas/consola-gitbash.png)
- [5000](5000/) · Excel: [`03-5000-2-2-20261219-183910.xlsx`](5000/03-5000-2-2-20261219-183910.xlsx) · [reporte](5000/report/index.html) · [Mailpit](5000/capturas/mailpit.png) · [consola](5000/capturas/consola-gitbash.png)
- [20000](20000/) · Excel: [`04-20000-2-2-20261219-184153.xlsx`](20000/04-20000-2-2-20261219-184153.xlsx) · [reporte](20000/report/index.html) · [Mailpit](20000/capturas/mailpit.png) · [consola](20000/capturas/consola-gitbash.png)

## Cómo se corrió

```bash
./azure/scale.sh 2-2
cd docs/jmeter/escalera
ENV_FILE=azure.env ./run-escalon.sh 2-2 01-500-send-notification.jmx
ENV_FILE=azure.env ./run-escalon.sh 2-2 02-2000-send-notification.jmx
ENV_FILE=azure.env ./run-escalon.sh 2-2 03-5000-send-notification.jmx
ENV_FILE=azure.env ./run-escalon.sh 2-2 04-20000-send-notification.jmx
```

Resumen de todas las topologías: [`../README.md`](../README.md) y [`../escalera.csv`](../escalera.csv).
