# Comparativa de topologías: 1-1 · 2-2 · 3-6 (Spring Cloud)

Resultados de la escalera de la arquitectura de microservicios síncronos: tres topologías (`gateway-notification`)
con cuatro tamaños cada una, contra Azure Container Apps y con los correos hacia Mailpit. El detalle de cada
topología está en su carpeta: [`1-1/`](1-1/README.md), [`2-2/`](2-2/README.md), [`3-6/`](3-6/README.md). Cada
carpeta tiene capturas, CSV y Excel por corrida, reporte de JMeter y logs de Azure. Los datos crudos salen de
[`escalera.csv`](escalera.csv) y de los CSV de cada corrida. Paso a paso con capturas:
[Word del despliegue](../../../Paso%20a%20paso%20para%20despliegue%20de%20spring%20cloud%20en%20azure.docx).

**Entorno.**

| Elemento | Valor |
|---|---|
| Fecha | 2026-12-19, 18:21–19:03 (hora de Colombia) |
| Región | Central US, environment `dns-student-env` |
| Imágenes | `*-spring-cloud:1.0` en `dnsstudentacr` |
| Contenedores | 0,5 vCPU / 1 GiB |
| Balanceo | `lb://notification-service` (Spring Cloud LoadBalancer + Eureka, round robin) |
| Generador | JMeter 5.6.3 (Java 21) en el PC del autor, por internet |
| Petición | Cada una genera un PDF (~1 KB) y lo envía por SMTP antes de responder |
| Remitente | `prueba-springcloud@gmail.com` |

## Tabla comparativa

Los percentiles son del `elapsed` de las muestras `POST /api/notifications`. *Total* va del primer `POST` al último
correo en Mailpit. Las columnas son las mismas de la escalera de eventos, para poner las dos tablas lado a lado en la
tesis.

| Tamaño | Métrica | 1-1 (1·1) | 2-2 (2·2) | 3-6 (3·6) |
|---|---|---|---|---|
| **500** | Throughput API | 18,9 req/s | 18,4 req/s | 19,0 req/s |
|  | p95 / máx | 219 / 753 ms | 184 / 435 ms | 136 / 375 ms |
|  | Errores (códigos) | 0 (200: 500) | 0 (200: 500) | 0 (200: 500) |
|  | Drenaje | 1 s | 0 s | 1 s |
|  | Total | 35 s | 33 s | 34 s |
|  | Correos | 500 / 500 | 500 / 500 | 500 / 500 |
| **2000** | Throughput API | 35,8 req/s | 36,2 req/s | 36,6 req/s |
|  | p95 / máx | 204 / 910 ms | 210 / 505 ms | 153 / 488 ms |
|  | Errores (códigos) | 0 (200: 2000) | 0 (200: 2000) | 0 (200: 2000) |
|  | Drenaje | 1 s | 1 s | 1 s |
|  | Total | 64 s | 62 s | 61 s |
|  | Correos | 2.000 / 2.000 | 2.000 / 2.000 | 2.000 / 2.000 |
| **5000** | Throughput API | 54,7 req/s | 51,5 req/s | 54,6 req/s |
|  | p95 / máx | 184 / 487 ms | 197 / 1196 ms | 147 / 594 ms |
|  | Errores (códigos) | 0 (200: 5000) | 0 (200: 5000) | 0 (200: 5000) |
|  | Drenaje | 1 s | 1 s | 1 s |
|  | Total | 98 s | 104 s | 98 s |
|  | Correos | 5.000 / 5.000 | 5.000 / 5.000 | 5.000 / 5.000 |
| **20000** | Throughput API | 95,6 req/s | 93,8 req/s | 94,3 req/s |
|  | p95 / máx | 238 / 697 ms | 267 / 1086 ms | 234 / 1351 ms |
|  | Errores (códigos) | 0 (200: 20000) | 0 (200: 20000) | 0 (200: 20000) |
|  | Drenaje | 0 s | 1 s | 1 s |
|  | Total | 217 s | 221 s | 220 s |
|  | Correos | 20.000 / 20.000 | 20.000 / 20.000 | 20.000 / 20.000 |

## Contra la arquitectura de eventos (mismo tamaño y topología equivalente)

| Tamaño | Topología | Métrica | Spring Cloud | Eventos (13 sep 2026) |
|---|---|---|---|---|
| 5000 | 2-2 / 2-2-2 | Throughput API · p95 | 51,5 req/s · 197 ms | 52,1 req/s · 262 ms |
| 5000 | 2-2 / 2-2-2 | Total hasta el último correo | 104 s | 175 s |
| 20000 | 3-6 / 3-6-6 | Throughput API · p95 | 94,3 req/s · 234 ms | 95,3 req/s · 238 ms |
| 20000 | 3-6 / 3-6-6 | Total hasta el último correo · correos | 220 s · 20.000 / 20.000 | 391 s · 20.000 / 20.000 |

Los valores de eventos vienen de `DOCUMENT-NOTIFICATION-SYSTEM/docs/jmeter/escalera/configuracion-servicios/README.md`.

La comparación se hace sobre **tiempo total hasta el último correo** y **completitud**, no solo sobre el throughput del
API. En eventos un `200` significa "aceptado y guardado", no "entregado": la entrega llega después, por el outbox y
Kafka. En Spring Cloud el `200` ya es una entrega aceptada por el SMTP, por eso el drenaje es ~1 s.

## Análisis

1. **El throughput no cambia con la topología** (~19, ~36, ~53 y ~95 req/s por tamaño, igual en 1-1, 2-2 y 3-6).
   - La carga la fija el cliente: es un modelo cerrado, con N hilos y una rampa. Cada hilo espera la respuesta antes
     de enviar la siguiente.
   - La latencia mediana se mantuvo en 112–133 ms en todos los casos, incluso con 40 hilos en 1-1. Una réplica de
     notification (0,5 vCPU) atendió 95 req/s sin saturarse: generó el PDF y envió el SMTP sin aumentar la latencia.
   - Por tanto, ningún escalón llevó al sistema a su límite. Agregar réplicas no puede subir un throughput que ya
     está limitado por la demanda.
   - Lo mismo pasa en eventos (52,1 y 95,3 req/s con los mismos planes): los números de throughput de ambas
     arquitecturas miden al generador más que al servidor.
2. **Más réplicas sí mejoran la cola de latencia en los tamaños medianos:**
   - p95 en 500: 219 → 184 → 136 ms;
   - p95 en 2000: 204 → 210 → 153 ms;
   - p95 en 5000: 184 → 197 → 147 ms.
   
   Con 6 réplicas cada una recibe menos peticiones simultáneas. En 20000 los p95 se igualan (234–267 ms) porque
   domina la red entre el cliente y Azure.
3. **El balanceo reparte de forma pareja.** En 2-2 cada réplica atendió ~50 % y en 3-6 ~16,7 %. Ver
   `distribucion-instancias.txt` de cada escalón y el reparto en el README de cada topología.
4. **Correos == respuestas 200 en todas las corridas válidas**, con drenaje de 0–1 s. Es la confirmación de que el envío
   es síncrono.
5. **Errores: 0 en las 12 corridas válidas.** La primera corrida de 3-6 con 500 tuvo 9 HTTP 500 y se repitió. Ver
   [`3-6/500-corrida-1-replicas-fantasma/`](3-6/500-corrida-1-replicas-fantasma/README.md).
   - Al pasar de 2-2 a 3-6, Container Apps creó una revisión nueva y apagó las réplicas anteriores.
   - Esas réplicas se dieron de baja en Eureka, pero los gateways siguieron enviándoles peticiones unos 40 s más. La
     causa son las cachés de Eureka (respuesta del servidor), del cliente (fetch cada 5 s) y del LoadBalancer (5 s).
   - Cada petición enviada a una IP que ya no existía esperó 30 s y terminó en 500.
   - En esta arquitectura cada uno de esos errores es **una notificación perdida**: nadie la reintenta. En eventos el
     mensaje queda en el outbox y se reenvía.

## Conclusión

- Con los planes de la escalera (hasta 40 hilos), la arquitectura Spring Cloud entregó 100 % de los correos en las
  tres topologías.
- El tiempo total fue ~1,7 veces menor que el de eventos: 104 s contra 175 s en 5000, y 220 s contra 391 s en 20000.
  La razón es que no hay cola ni scheduler entre la petición y el SMTP.
- La escalabilidad horizontal funciona: el gateway reparte entre todas las réplicas y bajan los percentiles altos.
  Para medir el techo de throughput habría que aumentar la concurrencia del cliente, o correr JMeter dentro de Azure.
- El costo de lo síncrono aparece en los cambios de topología. Una réplica que desaparece sigue recibiendo tráfico
  mientras vencen las cachés del registro, y esas peticiones se pierden.
- La comparación de fondo con eventos es esa: menor latencia de entrega, a cambio de no tener reintento.
