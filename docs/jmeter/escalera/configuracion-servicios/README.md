# Comparativa de topologías: 1-1 · 2-2 · 3-6 (Spring Cloud)

Resultados de la escalera de la arquitectura de microservicios síncronos. Contiene tres topologías
(`gateway-notification`) con cuatro tamaños cada una, contra Azure Container Apps y con los correos hacia
Mailpit. El detalle de cada topología, con capturas, CSV por corrida y reporte de JMeter, está en su carpeta:
[`1-1/`](1-1/README.md), [`2-2/`](2-2/README.md), [`3-6/`](3-6/README.md). Los datos crudos salen de
[`escalera.csv`](escalera.csv) y de los CSV de cada corrida.

**Entorno:** _fecha_, región _…_, imágenes _…_, commit _…_, balanceo `lb://` (Eureka) o ingress de ACA,
generador JMeter en _PC / VM en la misma región / Azure Load Testing_.

## Tabla comparativa

Los percentiles son del `elapsed` de las muestras `POST /api/notifications`. *Total* va del primer `POST`
al último correo en Mailpit. Las columnas son las mismas de la escalera de eventos, para poner las dos
tablas lado a lado en la tesis.

| Tamaño | Métrica | 1-1 (1·1) | 2-2 (2·2) | 3-6 (3·6) |
|---|---|---|---|---|
| **500** | Throughput API | | | |
| | p95 / máx | | | |
| | Errores (códigos) | | | |
| | Drenaje | | | |
| | Total | | | |
| | Correos | / 500 | / 500 | / 500 |
| **2000** | Throughput API | | | |
| | p95 / máx | | | |
| | Errores (códigos) | | | |
| | Drenaje | | | |
| | Total | | | |
| | Correos | / 2.000 | / 2.000 | / 2.000 |
| **5000** | Throughput API | | | |
| | p95 / máx | | | |
| | Errores (códigos) | | | |
| | Drenaje | | | |
| | Total | | | |
| | Correos | / 5.000 | / 5.000 | / 5.000 |
| **20000** | Throughput API | | | |
| | p95 / máx | | | |
| | Errores (códigos) | | | |
| | Drenaje | | | |
| | Total | | | |
| | Correos | / 20.000 | / 20.000 | / 20.000 |

## Contra la arquitectura de eventos (mismo tamaño y topología equivalente)

| Tamaño | Topología | Métrica | Spring Cloud | Eventos (13 sep 2026) |
|---|---|---|---|---|
| 5000 | 2-2 / 2-2-2 | Throughput API · p95 | | 52,1 req/s · 262 ms |
| 5000 | 2-2 / 2-2-2 | Total hasta el último correo | | 175 s |
| 20000 | 3-6 / 3-6-6 | Throughput API · p95 | | 95,3 req/s · 238 ms |
| 20000 | 3-6 / 3-6-6 | Total hasta el último correo · correos | | 391 s · 20.000 / 20.000 |

Los valores de eventos vienen de `DOCUMENT-NOTIFICATION-SYSTEM/docs/jmeter/escalera/configuracion-servicios/README.md`.
Compara **tiempo total hasta el último correo** y **completitud**, no solo el throughput del API: en eventos el
`200` no es una entrega, aquí sí.

## Análisis

_Por completar tras las corridas._ Preguntas a responder:

1. ¿El throughput del API cambia con la topología? En una arquitectura síncrona debería, porque cada petición
   ocupa un hilo de notification-service mientras habla con el SMTP. Si no cambia, revisar el cliente JMeter.
2. ¿Dónde está el cuello de botella: gateway, notification-service o Mailpit? Comparar 2-2 contra 3-6, que
   triplica notification sin triplicar el gateway.
3. ¿Hubo `503` o `5xx`? En esta arquitectura cada error es una notificación perdida, porque no hay reenvío.
   Es la diferencia de resiliencia frente a Outbox/SAGA.
4. ¿Correos en Mailpit == respuestas 200 en todas las corridas?

## Conclusión

_Por completar._
