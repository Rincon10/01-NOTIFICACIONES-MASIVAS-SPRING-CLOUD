# Topología 3-6: gateway 3 · notification 6

## Configuración

| Servicio | Réplicas | Recursos | Variables relevantes |
|---|---|---|---|
| api-gateway-service | 3 fija (`min=max=3`) | 0.5 vCPU · 1 GiB | `URL_EUREKA_SERVER`, `NOTIFICATION_URI` (si se usa el ingress de ACA en lugar de `lb://`) |
| notification-service | 6 fija (`min=max=6`) | 0.5 vCPU · 1 GiB | `MAIL_PROVIDER=smtp`, `MAIL_HOST=mailpit`, `MAIL_PORT=1025`, `SPRING_PROFILES_ACTIVE=prod` |
| discovery-service (Eureka) | 1 | 0.5 vCPU · 1 GiB | |
| config-service | 1 | 0.5 vCPU · 1 GiB | `CONFIG_GIT_LABEL` |
| Mailpit | 1 | 0.5 vCPU · 1 GiB | `MP_MAX_MESSAGES=50000` |

Balanceo: _anotar_ `lb://` (Eureka, round robin del gateway) o ingress de ACA.

Capturas de Azure a guardar en esta carpeta (mismo esquema que DOCUMENT-NOTIFICATION-SYSTEM):

| gateway | notification | Eureka |
|---|---|---|
| `01-gateway-3-instancias.png` | `02-notification-6-instancias.png` | `03-eureka-6-instancias.png` |

## Resultados

Percentiles calculados sobre el CSV de cada corrida (`elapsed` de las muestras `POST /api/notifications`).

| Escalón | threads × loops | Duración API | Throughput | Mediana | p90 | p95 | p99 | Máx | Errores (códigos) | Correos en Mailpit | Drenaje tras JMeter | Total escalón |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| 500 | 10 × 50 | | | | | | | | | / 500 | | |
| 2000 | 20 × 100 | | | | | | | | | / 2.000 | | |
| 5000 | 25 × 200 | | | | | | | | | / 5.000 | | |
| 20000 | 40 × 500 | | | | | | | | | / 20.000 | | |

Archivos por escalón, en su carpeta `<total>/`: `<num>-<total>-3-6-<fecha>.csv` (una fila por petición),
`report/index.html` (reporte de JMeter), `results.jtl` y la captura de Mailpit (`04-prueba-mailpit.png`).

### Lecturas

_Por completar tras las corridas._

## Cómo se corrió

```bash
cd docs/jmeter/escalera
./run-escalon.sh 3-6 01-500-send-notification.jmx
./run-escalon.sh 3-6 02-2000-send-notification.jmx
./run-escalon.sh 3-6 03-5000-send-notification.jmx
./run-escalon.sh 3-6 04-20000-send-notification.jmx
```

El resumen de todos los escalones de todas las topologías está en [`../escalera.csv`](../escalera.csv).
