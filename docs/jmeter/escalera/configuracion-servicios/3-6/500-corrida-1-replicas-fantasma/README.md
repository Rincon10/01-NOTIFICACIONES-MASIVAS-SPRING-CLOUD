# Topología 3-6, escalón 500, corrida 1: réplicas fantasma en el registro de Eureka

Corrida del 2026-12-19, 18:48:17 (hora de Colombia; 23:48 UTC). Resultado:

- **491/500 respuestas 200 y 9 HTTP 500**;
- 491 correos en Mailpit.

El escalón se repitió limpio (500/500) en [`../500/`](../500/).

## Qué pasó

| Hora (UTC) | Evento | Evidencia |
|---|---|---|
| 23:47:00 | `scale.sh 3-6` cambia `min/max` de notification de 2 a 6. Container Apps crea la **revisión 0000003** y apaga la 0000002 | `az containerapp revision list` |
| 23:47:23–28 | Las 6 réplicas nuevas se registran en Eureka | `logs-azure/discovery-spring-cloud.log` (`Registered instance ... UP`) |
| ~23:48:00 | `scale.sh` ve responder las 6 réplicas nuevas y da la topología por lista | `../escalado-3-6.txt` |
| 23:48:06–10 | Las 2 réplicas de la revisión anterior pasan a `DOWN` y se dan de baja (`Cancelled instance`) | `logs-azure/discovery-spring-cloud.log` |
| 23:48:20–23:48:53 | El gateway sigue eligiendo esas IPs. 9 peticiones esperan 30 s y terminan en 500: `ConnectTimeoutException: connection timed out after 30000 ms: /100.100.203.81:8080` | `logs-azure/gateway-*.log`, CSV (columna `elapsed` ≈ 30100 ms, `instance` vacío) |

## Por qué

Una baja en Eureka no llega de inmediato al gateway. Pasa por tres cachés:

1. la caché de respuestas del servidor Eureka (`response-cache-update-interval`, 30 s por defecto);
2. el fetch del registro en el gateway (`registry-fetch-interval-seconds=5`);
3. la caché del LoadBalancer (`spring.cloud.loadbalancer.cache.ttl=5s`).

Mientras tanto, el round robin sigue eligiendo las réplicas que ya no existen. El gateway no reintenta en otra
instancia: no hay `Retry` configurado en la ruta, y el circuit breaker solo existe con el perfil `circuitbreaker`.
Por eso cada una de esas peticiones es una notificación que no se envió.

## Lecciones para la tesis

- En la arquitectura síncrona, un cambio de topología o la caída de una réplica produce errores visibles al cliente
  durante decenas de segundos, aunque el resto de réplicas esté sano.
- Mitigaciones posibles, ninguna activa en el benchmark:
  - filtro `Retry` en la ruta del gateway (para errores de conexión);
  - bajar `eureka.server.response-cache-update-interval-ms` o desactivar `use-read-only-response-cache`;
  - el perfil `circuitbreaker`;
  - esperar unos 60 s después de escalar antes de medir.

## Archivos

- `01-500-3-6-20261219-184817.csv` y `.xlsx`: CSV de JMeter de esta corrida y su Excel. El Excel tiene las capturas
  originales en la hoja Capturas, extraídas también en `capturas/`.
- `logs-azure/`: Eureka y los gateways con los `ConnectTimeoutException`.
