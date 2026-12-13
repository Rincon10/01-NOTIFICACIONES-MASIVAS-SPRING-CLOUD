# Benchmark comparativo de las tres alternativas

Protocolo para comparar con el mismo método las tres arquitecturas evaluadas en la tesis:

| Id | Alternativa | Repositorio | Entrada de la carga |
|----|-------------|-------------|---------------------|
| **SB** | Procesamiento por lotes (Spring Batch) | `02-NOTIFICACIONES-MASIVAS-SPRING-BATCH` | Un job sobre N clientes en BD |
| **SC** | Microservicios síncronos (Spring Cloud) | `01-NOTIFICACIONES-MASIVAS-SPRING-CLOUD` | N peticiones HTTP al gateway |
| **EDA** | Microservicios por eventos (Kafka + SAGA/Outbox) | `DOCUMENT-NOTIFICATION-SYSTEM` | N peticiones HTTP al orquestador |

Las tres envían los correos por SMTP al **mismo Mailpit**, así que el número de correos que este registra es una medida de entrega final que vale igual para las tres.

## 1. Qué responde este benchmark (observaciones del acta 30-2)

| Observación del jurado | Cómo la atiende el protocolo |
|---|---|
| Separar solicitudes HTTP aceptadas de notificaciones completadas | Dos métricas distintas: **aceptación** (JTL de JMeter) y **entrega** (conteo de Mailpit + tiempo hasta el último correo) |
| Cada escenario se ejecutó una sola vez | **3 repeticiones** como mínimo por celda (5 si la varianza es alta). Se reportan la mediana y el rango |
| El cliente JMeter pudo limitar el throughput | Verificación de saturación del cliente (sección 5) y generador en la misma región que el sistema |
| Escalabilidad de Spring Batch frente a su capacidad distribuida | SB se mide escalando particiones (`gridSize`) y varias instancias (`shardCount`), no solo con un hilo |
| Demostrar con pruebas reproducibles la recuperación ante fallos | Escenario de fallo inyectado (sección 6), igual para las tres alternativas |
| Las pruebas de carga corresponden solo a la arquitectura de eventos | Las tres alternativas se miden con la misma carga, el mismo Mailpit y los mismos recursos |

## 2. Variables controladas

- **Recursos por contenedor:** 0.5 vCPU y 1 GiB, igual que en la tesis (tabla de entorno experimental). En local, con `deploy.resources.limits` de docker compose.
- **Mailpit:** una réplica de 0.5 vCPU y 1 GiB con `MP_MAX_MESSAGES` mayor al volumen máximo. Se vacía antes de cada corrida (`DELETE /api/v1/messages`).
- **Volúmenes:** 500, 2.000, 5.000 y 20.000 notificaciones (los mismos de la tesis).
- **Mensaje y documento:** el mismo asunto, un cuerpo de tamaño similar y **el mismo documento adjunto**. Cada
  petición genera un PDF de una página con la misma lógica que `ContentGeneratorImpl` de la arquitectura de eventos
  (`DocumentGenerator` en notification-service) y lo adjunta al correo. Así las dos arquitecturas hacen el mismo
  trabajo por notificación. La diferencia es de diseño, no de carga: en eventos la generación es un microservicio
  aparte comunicado por Kafka; aquí ocurre en línea, dentro de la petición HTTP, y por eso su costo entra en la
  latencia que ve el cliente. Para aislar ese costo, el mismo plan se puede correr con `DOCUMENT_TYPE=NONE`.
  Referencia local (13-dic-2026, 1 gateway y 2 réplicas, 2.000 peticiones, dos corridas alternadas de cada una):
  media 6,1–8,0 ms sin documento frente a 9,5–10,1 ms con PDF, y 2.000/2.000 PDF íntegros en el SMTP.
- **Región y red:** el sistema, Mailpit y el generador de carga van en la misma región de Azure.
- **Versiones:** se registra el commit de cada repositorio en cada corrida.

## 3. Topologías equivalentes

Las alternativas no tienen los mismos componentes. Por eso la comparación se hace por **capacidad de procesamiento** (contenedores que envían correos) y se reporta aparte el costo de la infraestructura de soporte.

| Nivel | SB (Spring Batch) | SC (Spring Cloud) | EDA (eventos) |
|---|---|---|---|
| **N1** | 1 instancia, `gridSize=1` | `1-1` (gateway 1, notification 1) | 1-1-1 |
| **N2** | 1 instancia `gridSize=4`, o 2 instancias (`shardCount=2`) | `2-2` (gateway 2, notification 2) | 2-2-2 |
| **N3** | 3 instancias (`shardCount=3`) con `gridSize=2` cada una | `3-6` (gateway 3, notification 6) | 3-6-6 |
| Soporte fijo | PostgreSQL | Eureka, Config Server | Kafka, Schema Registry, PostgreSQL |

> SB escala de dos formas: con hilos dentro del contenedor (particionado local, limitado por la vCPU) y repartiendo el rango de ids entre instancias (`shardIndex`/`shardCount`). La forma distribuida "nativa" de Spring Batch es el particionado remoto (manager/worker sobre mensajería o BD, ref. [37] de la tesis). La implementación actual usa particiones locales con sharding estático entre instancias, y así debe describirse en el documento.

## 4. Métricas

| Métrica | Definición | SB | SC | EDA |
|---|---|:-:|:-:|:-:|
| Latencia de aceptación p50/p95/p99 | Tiempo de respuesta HTTP (JTL) | – (un solo `POST` 202) | ✔ | ✔ |
| Tasa de error HTTP | Fallidas / total en JTL | – | ✔ | ✔ |
| **Tiempo de entrega total** | Inicio de la carga → último correo en Mailpit | ✔ | ✔ | ✔ |
| **Throughput entregado** | Correos en Mailpit / tiempo de entrega total | ✔ | ✔ | ✔ |
| Tiempo de drenaje | Fin de JMeter → último correo en Mailpit | ≈ duración del job | ≈ 0 (es síncrono) | ✔ |
| **Completitud** | Correos únicos en Mailpit / N | ✔ | ✔ | ✔ |
| Duplicados | Correos en Mailpit − destinatarios únicos | ✔ | ✔ | ✔ |
| Costo de infraestructura | Σ vCPU·tiempo de todos los contenedores, incluido el soporte | ✔ | ✔ | ✔ |

Con estas definiciones se evita presentar el throughput HTTP como si fuera throughput de notificaciones. En SC las dos cifras coinciden porque el envío es síncrono; en EDA y SB no.

Para contar duplicados se agrupan los destinatarios de Mailpit (`GET /api/v1/messages`, paginado). Por eso cada notificación debe llevar un destinatario único: el seeder de SB y el plan JMeter de SC ya lo hacen.

## 5. Generador de carga y validez del cliente

1. Ejecutar JMeter desde una VM o una Azure Container Instance **en la misma región**, nunca desde el portátil. Otra opción es **Azure Load Testing**, que usa JMeter administrado y reparte la carga entre varios *engines*.
2. **Prueba de saturación del cliente:** con la topología más grande, duplicar los hilos de JMeter. Si el throughput HTTP no sube y la latencia tampoco, el límite está en el cliente y no en el sistema. Se documenta el CPU del generador (debe quedar por debajo del 70 %).
3. Usar modelo **abierto** para comparar topologías: *Constant Throughput Timer* o *Arrivals Thread Group* con una tasa objetivo (por ejemplo 50, 100 y 200 req/s). Con el modelo cerrado (N hilos × M iteraciones), el throughput queda atado a la latencia, y eso explica por qué en la V2 fue casi igual en todas las topologías.
4. **Línea base de Mailpit:** medir cuántos correos por segundo acepta Mailpit por sí solo (por ejemplo, SB con `gridSize=8`). Si una alternativa se acerca a ese techo, el cuello de botella es Mailpit y así se reporta.

## 6. Escenario de recuperación ante fallos (reproducible)

El mismo fallo para las tres: **Mailpit no disponible durante 30 s a mitad de una carga de 5.000**.

```bash
# docker compose (local)
docker compose stop mailpit && sleep 30 && docker compose start mailpit
# Azure
az containerapp revision deactivate ... # o escalar mailpit a 0 réplicas y volver a 1
```

| Alternativa | Comportamiento esperado | Qué se mide |
|---|---|---|
| SB | El chunk se reintenta 3 veces con backoff. Si el fallo persiste, el job queda `FAILED`; `POST /api/jobs/{id}/restart` retoma solo las particiones pendientes | Correos perdidos (0 esperado), duplicados (≤ 1 chunk por partición), tiempo de recuperación |
| SC | Las peticiones durante el corte devuelven 503 y **no hay reenvío automático** | Peticiones 503 = notificaciones perdidas, salvo que el cliente reintente |
| EDA | El consumidor reintenta y la SAGA/Outbox conserva el estado | Correos perdidos, duplicados, tiempo hasta completar |

Este escenario aporta la evidencia experimental de resiliencia que, según el jurado 2, no se había validado. La prueba automatizada `NotificationJobIntegrationTests.failsWhenSmtpIsDownAndRestartResumesPendingPartitions` la reproduce para SB.

## 7. Matriz de ejecución

La matriz completa sería 3 alternativas × 4 volúmenes × 3 niveles × 3 repeticiones = **108 corridas**. Si el tiempo no alcanza, una versión reducida que sigue siendo defendible:

- Volúmenes **2.000 y 20.000** con los 3 niveles y 3 repeticiones: 54 corridas.
- 500 y 5.000 solo en N2, con 3 repeticiones: 18 corridas.
- Escenario de fallo: 3 alternativas × 3 repeticiones: 9 corridas.

Buenas prácticas:

- Una corrida de **calentamiento** por configuración, que se descarta (JIT y pools).
- Alternar el orden de las corridas entre alternativas para no favorecer a ninguna por la hora o la carga de Azure.
- Esperar a que las réplicas estén *Ready* (y registradas en Eureka, en SC) antes de empezar.
- Guardar JTL, CSV y capturas de Mailpit de **todas** las corridas en los anexos, también las fallidas o interrumpidas.

## 8. Ejecución

```bash
# SB (repo 02-NOTIFICACIONES-MASIVAS-SPRING-BATCH)
./scripts/benchmark.sh 20000 4 1            # volumen, gridSize, repetición

# SC (este repo): escalera por topología, igual que en el repo de eventos
cd docs/jmeter/escalera
NOTA=rep1 ./run-escalon.sh 1-1 04-20000-send-notification.jmx
# o el script genérico: threads × loops = volumen
./scripts/benchmark.sh 40 500 1-1 1
```

La escalera de Spring Cloud ([`docs/jmeter/escalera/`](jmeter/escalera/README.md)) usa los mismos hilos, rampas
y loops que la de eventos, y deja los resultados en `configuracion-servicios/<topología>/<tamaño>/`.

Cada script vacía Mailpit, lanza la carga, espera la entrega y agrega una línea a `results/*.csv`. Para EDA se reutiliza `docs/jmeter/create-document.jmx` del repositorio DOCUMENT-NOTIFICATION-SYSTEM con el mismo procedimiento de conteo en Mailpit.

## 9. Reporte

- Una tabla por métrica con la **mediana [mín–máx]** de las repeticiones por alternativa, volumen y nivel.
- Gráfica del throughput entregado contra el nivel de escalado (una línea por alternativa) y otra de la completitud.
- Redactar los resultados como lo que el experimento mide. Por ejemplo: "en este entorno y con Mailpit como sumidero, SB entregó X correos/s". No convertirlos en garantías generales ni extrapolar a proveedores reales (rebotes, cuotas), que quedan fuera del alcance.
- La matriz de decisión debe citar estas mediciones en los criterios de rendimiento, escalabilidad y disponibilidad. Así los pesos y los puntajes quedan trazados a la evidencia (observaciones 2 y 4 del jurado 1).
