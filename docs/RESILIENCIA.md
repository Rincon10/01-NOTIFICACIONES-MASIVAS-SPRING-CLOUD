# Resiliencia: Circuit Breaker (Resilience4j) en el gateway

Esta alternativa es síncrona: el cliente llama al gateway, el gateway a notification-service y este al SMTP, todo
dentro de la misma petición. Si el SMTP cae, la petición falla. Aquí se demuestra qué aporta un **Circuit Breaker**
en ese escenario y, sobre todo, qué **no** resuelve.

## El patrón

Un interruptor entre el gateway y notification-service. Si muchas llamadas recientes fallan, el circuito se
**abre**: durante un tiempo el gateway no llama al servicio y responde de inmediato con un *fallback*. Pasado ese
tiempo deja pasar unas llamadas de prueba (**semiabierto**). Si funcionan, se **cierra**; si fallan, se abre otra vez.

```
             tasa de fallas >= 50 % (con al menos 5 llamadas)
   CERRADO ──────────────────────────────────────────────► ABIERTO
     ▲                                                       │  responde el fallback
     │ las 2 llamadas de prueba funcionan                    │  sin llamar al servicio
     │                                                       │  durante 10 s
     └──────────── SEMIABIERTO ◄─────────────────────────────┘
                       │
                       └── alguna llamada de prueba falla ──► ABIERTO
```

- **Sí resuelve:** protege al servicio que falla y al resto del sistema. No se acumulan hilos ni conexiones
  esperando, el cliente recibe la respuesta en milisegundos y el servicio se recupera sin tráfico encima.
- **No resuelve:** **no envía ni guarda la notificación**. El fallback solo informa que no se pudo, y si el cliente
  no reintenta, la notificación se pierde. Por eso no reemplaza al bróker de la arquitectura de eventos.

## Cómo se integra Resilience4j en Spring Cloud

Resilience4j se usa de dos formas; las dos crean el mismo circuito, con los mismos estados, parámetros y endpoints de
Actuator:

| Forma | Dónde va |
|---|---|
| Anotación `@CircuitBreaker(name = "...", fallbackMethod = "...")` (`resilience4j-spring-boot3`) | Sobre un método Java que llama a otro servicio (WebClient, Feign, RestTemplate) |
| Filtro `CircuitBreaker` de Spring Cloud Gateway (Spring Cloud CircuitBreaker con Resilience4j) | Sobre una ruta del gateway, en el yml |

En este MVP la única llamada entre servicios es gateway → notification-service, y las rutas del gateway se declaran
en yml, sin un método Java por petición donde poner la anotación. Por eso se usa el **filtro**, que es la forma que
Spring Cloud Gateway ofrece para este patrón.

## Implementación (perfil opcional `circuitbreaker`)

Está **apagado por defecto**: el gateway sin perfil es el mismo del benchmark. Se activa con
`SPRING_PROFILES_ACTIVE=circuitbreaker` (o `--spring.profiles.active=circuitbreaker`).

| Pieza | Archivo |
|---|---|
| Dependencia `spring-cloud-starter-circuitbreaker-reactor-resilience4j` (versión de `spring-cloud-dependencies` 2024.0.0) | `02-api-gateway-service/pom.xml` |
| Ruta con el filtro, parámetros del circuito y endpoints de Actuator | `02-api-gateway-service/src/main/resources/application-circuitbreaker.yml` |
| Fallback: `503` con `"source":"api-gateway-fallback"` | `02-api-gateway-service/.../FallbackController.java` |
| Prueba: con el servicio inalcanzable, 5 fallas abren el circuito y la siguiente llamada ni se intenta | `02-api-gateway-service/src/test/.../CircuitBreakerProfileTests.java` |

Parámetros (se pueden cambiar con variables de entorno):

| Parámetro | Valor | Variable |
|---|---|---|
| Ventana: últimas N llamadas | 10 | `CB_WINDOW` |
| Llamadas mínimas antes de decidir | 5 | `CB_MIN_CALLS` |
| Umbral de fallas para abrir | 50 % | `CB_FAILURE_RATE` |
| Tiempo abierto | 10 s | `CB_OPEN_WAIT` |
| Llamadas de prueba en semiabierto | 2 | — |
| Tiempo máximo por llamada (más lenta = falla) | 3 s | `CB_TIMEOUT` |
| Respuestas que cuentan como falla | 500, 503 | — |

Estado en vivo: `GET /actuator/circuitbreakers`. Historial: `GET /actuator/circuitbreakerevents/notificationCB`.

### ¿Por qué no un Retry en el gateway?
Spring Cloud Gateway tiene un filtro `Retry`, pero no conviene con `POST /api/notifications`. Si el servicio ya envió
el correo y la respuesta se perdió por un timeout, el reintento envía otro, y el cliente recibe un duplicado. Reintentar
solo es seguro en operaciones idempotentes o con una clave de idempotencia, que este MVP no tiene.

## Evidencia

**Escenario:** una notificación con PDF cada 0,5 s durante 62 s. El SMTP cae 27 s (del segundo ≈ 5 al 32 en el reloj
de la prueba). Eureka, el gateway con el perfil `circuitbreaker` y una réplica de notification-service, en local.
Ejecutado el 18-dic-2026. Archivos en [`evidencias/circuit-breaker/`](evidencias/circuit-breaker/).

| Peticiones | Tiempo | Estado | Qué pasó |
|---|---|---|---|
| #1–9 | 0–4,6 s | CERRADO | Normal: enviadas (14–49 ms) |
| #10–14 | 5,1–7,3 s | CERRADO → **ABIERTO** | Cae el SMTP. notification-service responde 503, la tasa de fallas sube 10 % → 50 % y el circuito se abre |
| #15–32 | 7,8–17,0 s | ABIERTO | **Cortadas**: el gateway responde el fallback sin llamar al servicio |
| #33–34 | 17,5–18,1 s | SEMIABIERTO → ABIERTO | Las 2 llamadas de prueba fallan (el SMTP sigue caído) |
| #35–52 | | ABIERTO | Cortadas |
| #53–54 | 28,3–28,8 s | SEMIABIERTO → ABIERTO | Nuevas pruebas, fallan |
| #55–72 | | ABIERTO | Cortadas. **El SMTP volvió a los 32 s (#60), pero el circuito sigue abierto** |
| #73–74 | 39,1–39,6 s | SEMIABIERTO → **CERRADO** | Las pruebas funcionan |
| #75–113 | 40,2–61,6 s | CERRADO | Normal |

| Medida | Valor | Qué demuestra |
|---|---|---|
| Peticiones durante la caída del SMTP | 50 | |
| …que llegaron al servicio caído | **9** (`smtp-intermitente.log`: 9 conexiones rechazadas) | El circuito redujo **82 %** la carga sobre el componente que fallaba |
| …cortadas sin llamar al servicio | **41**, respondidas en 0–33 ms | Falla rápida |
| Cortadas con el SMTP ya recuperado | **13** (#60–72, ≈ 7 s) | Costo del patrón: la recuperación se detecta solo con la siguiente prueba |
| Notificaciones perdidas | **63 de 113** (9 + 41 + 13) | **El Circuit Breaker no evita la pérdida** |
| Correos entregados | 50, con 50 PDF íntegros | |

Transiciones registradas por Resilience4j (`resultado-eventos.json`): `OPEN_TO_HALF_OPEN` → `HALF_OPEN_TO_OPEN`
(dos veces) → `OPEN_TO_HALF_OPEN` → `HALF_OPEN_TO_CLOSED`. La apertura inicial (`CLOSED_TO_OPEN`) ya no está en el
búfer de eventos, que guarda solo los más recientes; se ve en la fila #14 de `resultado.csv`. Una tasa de fallas de
`-1.0%` significa que todavía no había las 5 llamadas mínimas para calcularla.

| Archivo | Contenido |
|---|---|
| `resultado.txt` / `resultado.csv` | Petición por petición: HTTP, latencia, resultado, estado del circuito, tasa de fallas, llamadas cortadas |
| `resultado-eventos.json` | Eventos del circuito según `/actuator/circuitbreakerevents` |
| `smtp-intermitente.log` | Cada conexión que llegó al SMTP (prueba que las cortadas no llegaron) |
| `gateway.log`, `notification.log`, `eureka.log` | Logs de los servicios (usuario y equipo anonimizados) |

### Limitaciones del experimento
- Local, no en Azure: muestra el **comportamiento**, no el rendimiento.
- El SMTP falló rechazando la conexión (421). La lentitud la cubriría el límite de 3 s, que no se probó aquí.
- El Mailpit es un sustituto que valida cada PDF (`scripts/resiliencia/mailpit_simulado.py`).
- Una sola ejecución. La secuencia de estados se repitió igual en una segunda ejecución sobre la misma configuración.

## Reproducir

Requisitos: Java 21, Maven y Python 3. Cada línea en una terminal distinta, desde la raíz del repo:

```bash
(cd 01-discovery-service && mvn -B -q package -DskipTests)
(cd 02-api-gateway-service && mvn -B -q package -DskipTests)
(cd 04-notification-service && mvn -B -q package -DskipTests)

python scripts/resiliencia/mailpit_simulado.py                       # SMTP 1025, API 8025
python scripts/resiliencia/smtp_intermitente.py --caida-desde 8 --caida-hasta 35   # SMTP 2525 que cae del s 8 al 35
java -jar 01-discovery-service/target/servicio-eureka-server-0.0.1-SNAPSHOT.jar
java -jar 04-notification-service/target/notification-service-0.0.1-SNAPSHOT.jar \
     --server.port=8181 --spring.cloud.config.enabled=false --spring.config.import= --spring.mail.port=2525
java -jar 02-api-gateway-service/target/servicio-gateway-0.0.1-SNAPSHOT.jar --spring.profiles.active=circuitbreaker

# Esperar a que notification-service esté en Eureka y enviar unas peticiones con el SMTP arriba antes de empezar,
# para que la ventana del circuito no arrastre fallas del arranque. Luego:
python scripts/resiliencia/demo_circuit_breaker.py 62 resultado.csv
```

## Relación con las otras arquitecturas

| Mismo fallo (el SMTP cae) | Spring Batch | Spring Cloud + Circuit Breaker | Eventos (Kafka + Outbox) |
|---|---|---|---|
| Fallo breve | Lo absorbe con reintentos y backoff | Fallan las peticiones de ese momento | Lo absorbe: el evento espera en el bróker |
| Fallo largo | Job `FAILED` sin perder nada; el reinicio completa | Corta rápido, pero **las notificaciones se pierden** | Los eventos esperan hasta que el SMTP vuelve |
| ¿Quién recupera lo pendiente? | Reinicio manual o programado | Nadie: depende del cliente | El propio sistema |

La evidencia de Spring Batch (reintentos con backoff y reinicio) está en el repo `02-NOTIFICACIONES-MASIVAS-SPRING-BATCH`,
en `docs/RESILIENCIA.md`.
