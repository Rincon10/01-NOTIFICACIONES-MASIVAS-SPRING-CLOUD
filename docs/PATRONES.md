# Patrones de la arquitectura Spring Cloud

Este documento explica qué patrones de microservicios usa la solución y cómo están configurados de verdad en el código
y en Azure. Por cada patrón se indica:

- qué problema resuelve;
- qué componente lo implementa;
- con qué valores está configurado;
- qué consecuencia tiene en las pruebas de carga.

Los valores salen de los `application.properties`/`.yml` de cada servicio. Cuando una propiedad no se fija, se indica
el valor por defecto del framework (Spring Boot 3.4, Spring Cloud 2024).

Diagramas relacionados: [`diagramas/`](diagramas/README.md).

## Resumen

| Patrón | Componente | Dónde está configurado |
|---|---|---|
| API Gateway (punto único de entrada) | `api-gateway-service` (Spring Cloud Gateway) | `02-api-gateway-service/.../application.yml` |
| Service Registry / Service Discovery | `discovery-service` (Eureka Server) + clientes Eureka | `01-discovery-service/.../application.properties` |
| Client-side load balancing | Spring Cloud LoadBalancer dentro del gateway | `02-api-gateway-service/.../application.properties` |
| Externalized / Centralized Configuration | `config-service` (Spring Cloud Config Server) + repo Git | `03-config-service/...`, repo `01-NOTIFICACIONES-MASIVAS-SPRING-CLOUD-CONFIG` |
| Heartbeat + lease (registro con vencimiento) | Clientes Eureka ↔ Eureka Server | valores por defecto de Eureka + `eviction-interval` |
| Health Check API | Spring Boot Actuator (`/actuator/health`) | `management.*` en gateway, notification y discovery |
| Health probes de la plataforma | Azure Container Apps (liveness/readiness/startup) | configuración de la app en Azure |
| Circuit Breaker + Fallback | Resilience4j en el gateway (perfil `circuitbreaker`) | `application-circuitbreaker.yml`, `FallbackController` |
| Timeout | JavaMail (SMTP) y TimeLimiter de Resilience4j | `spring.mail.properties.*timeout*`, `timelimiter` |
| Observabilidad (métricas) | Micrometer + Prometheus | `/actuator/prometheus`, contadores `notifications.*` |
| Request/Response síncrono | Toda la cadena gateway → notification → SMTP | diseño de `NotificationServiceSmtpImpl` |

## 1. API Gateway

**Problema.** Los clientes no deben conocer cuántas réplicas hay ni dónde están.

**Implementación.** `api-gateway-service` es la **única app con ingress externo** en Azure (`gateway-spring-cloud`).
Tiene una sola ruta:

```yaml
- id: notification-service
  uri: ${NOTIFICATION_URI:lb://notification-service}
  predicates: [ Path=/api/notifications/** ]
  filters:   [ StripPrefix=0 ]
```

- `lb://` le pide al gateway que resuelva el nombre lógico `notification-service` con el registro de Eureka y balancee
  entre sus réplicas (sección 3).
- Spring Cloud Gateway es reactivo (Netty): no reserva un hilo por petición mientras espera la respuesta del servicio.
- JMeter siempre entra por aquí. Así se mide la arquitectura completa, no un servicio aislado.

## 2. Service Registry y Service Discovery (Eureka)

**Problema.** Las réplicas aparecen y desaparecen (escalado, reinicios), y sus IPs cambian.

**Implementación.**

- **Registro (servidor):** `discovery-service` con `@EnableEurekaServer`. No se registra a sí mismo
  (`register-with-eureka=false`, `fetch-registry=false`): es un servidor único, sin réplicas de Eureka.
- **Auto-registro (cliente):** cada réplica de `notification-service` se registra al arrancar. Usa:
  - `eureka.instance.instance-id=notification-service:<valor aleatorio>`, para que cada réplica sea una entrada
    distinta aunque todas usen el puerto 8080;
  - `eureka.instance.prefer-ip-address=true`, para registrarse con la IP del contenedor y no con el hostname.
- **Descubrimiento del lado del cliente:** el gateway descarga el registro completo y decide él mismo a qué réplica
  llamar. No hay un balanceador central entre gateway y notification (*client-side discovery*).

| Propiedad | Valor | Origen |
|---|---|---|
| `eureka.client.registry-fetch-interval-seconds` (gateway) | **5 s** | configurado (por defecto son 30 s) |
| `eureka.server.eviction-interval-timer-in-ms` | **10 000 ms** | configurado (por defecto 60 000) |
| `eureka.server.enable-self-preservation` | **false** | configurado (por defecto true) |
| `eureka.instance.lease-renewal-interval-in-seconds` | 30 s | por defecto |
| `eureka.instance.lease-expiration-duration-in-seconds` | 90 s | por defecto |

**Eureka por HTTPS en Azure.** Los clientes usan
`URL_EUREKA_SERVER=https://discovery-spring-cloud.internal.<dominio>/eureka`. Con `http://discovery-spring-cloud/eureka`
pasaba lo siguiente:

- El registro (POST) funcionaba, pero la lectura del registro (`GET /eureka/apps/`) recibía **403** del ingress de
  Container Apps.
- El motivo: el cliente HTTP de Eureka (Apache HttpClient 5.4.1) agrega `Upgrade: TLS/1.2` a los GET por http, y el
  proxy del ingress los rechaza.
- Sin registro, el gateway respondía 503 a todas las peticiones.

La traza está en [`evidencias/despliegue-azure-2026-12-19/tiempos.txt`](evidencias/despliegue-azure-2026-12-19/tiempos.txt).

**Por qué se desactivó la auto-preservación.** Con *self-preservation* activa, cuando muchas instancias dejan de
renovar a la vez, Eureka deja de expulsarlas por si el fallo es de red. En las pruebas se escala de 6 a 1 réplicas.
Con la protección activa, el gateway seguiría viendo réplicas que ya no existen.

## 3. Balanceo de carga del lado del cliente (Spring Cloud LoadBalancer)

- El gateway usa Spring Cloud LoadBalancer con el algoritmo por defecto, **round-robin**, sobre las instancias que
  Eureka reporta como `UP`.
- `spring.cloud.loadbalancer.cache.ttl=5s`: la lista de instancias se cachea 5 s dentro del gateway.
- **Hay dos capas de balanceo en Azure:**
  1. El ingress de Container Apps reparte las peticiones de JMeter entre las réplicas del **gateway**.
  2. Cada gateway reparte entre las réplicas de **notification** con LoadBalancer + Eureka.
- **Evidencia del balanceo.** Cada respuesta trae `instance`, el nombre de la réplica (`CONTAINER_APP_REPLICA_NAME`).
  `run-escalon.sh` lo cuenta en `distribucion-instancias.txt`.
- **Plan B (`LB_MODE=aca`).** Si las IPs registradas en Eureka no fueran alcanzables entre apps, el gateway llama a
  `http://notification-spring-cloud` y el balanceo lo hace el ingress interno de ACA. Si se usa, se declara en los
  resultados.

## 4. Configuración centralizada (Spring Cloud Config)

**Problema.** Cambiar remitente, SMTP o proveedor sin reconstruir imágenes, y tener la misma configuración en todas
las réplicas.

**Implementación.**

- `config-service` (Config Server) lee el repo público
  `github.com/Rincon10/01-NOTIFICACIONES-MASIVAS-SPRING-CLOUD-CONFIG`, rama `CONFIG_GIT_LABEL` (por defecto `master`).
  El repo no se despliega: el Config Server lo clona.
- `notification-service` lo importa al arrancar:
  - `spring.config.import=optional:configserver:${CONFIG_SERVER_URL}`;
  - con `SPRING_PROFILES_ACTIVE=prod` recibe `notification-service-prod.properties`.
- Las propiedades remotas tienen prioridad sobre las locales. Por eso el repo de config usa placeholders con default,
  por ejemplo `notification.mail.from=${MAIL_FROM:no-reply@notificaciones.local}`. El valor final lo da la variable de
  entorno de la app. En Azure es `MAIL_FROM=prueba-springcloud@gmail.com`, que identifica los correos de esta
  arquitectura en Mailpit.
- `optional:`: si el Config Server no responde, el servicio arranca con su configuración local en lugar de fallar.
  Es una degradación controlada.
- El Config Server no se registra en Eureka. El cliente lo encuentra por URL fija (`http://config-spring-cloud`), que
  resuelve el DNS interno de Container Apps.

## 5. Heartbeat y lease: cuánto tarda el sistema en "ver" una réplica

Eureka no sondea a los servicios. Cada cliente **envía un latido (renew)** cada 30 s. Si el servidor no recibe
latidos durante 90 s (*lease*), la marca vencida. La barrida de expulsión corre cada 10 s.

| Evento | Tiempo hasta que el gateway lo refleja |
|---|---|
| Réplica nueva | arranque de Spring Boot + registro + hasta 5 s (fetch del gateway) + hasta 5 s (caché del LoadBalancer) |
| Réplica que se apaga ordenadamente | el cliente se des-registra al cerrarse, pero el gateway lo ve hasta ~40 s después: caché de respuestas del servidor Eureka (`response-cache-update-interval`, 30 s por defecto) + fetch (5 s) + caché del LoadBalancer (5 s) |
| Réplica que muere de golpe | hasta 90 s de *lease* + 10 s de barrido + hasta 30 s de caché de respuestas de Eureka + 5 s de fetch + 5 s de caché ≈ **140 s** |

**Evidencia medida.** En la escalera, al pasar de 2-2 a 3-6, Container Apps apagó las réplicas de la revisión anterior.

- Se dieron de baja en Eureka a las 23:48:10 UTC.
- Entre las 23:48:20 y las 23:48:53, el gateway todavía les envió 9 peticiones. Cada una esperó 30 s y terminó en
  HTTP 500.
- Detalle: [`jmeter/escalera/configuracion-servicios/3-6/500-corrida-1-replicas-fantasma/`](jmeter/escalera/configuracion-servicios/3-6/500-corrida-1-replicas-fantasma/README.md).

**Consecuencias:**

- Mientras vencen las cachés, el gateway puede enviar peticiones a una réplica que ya no existe. Esas peticiones fallan y,
  sin el perfil `circuitbreaker`, nadie las reintenta.
- `azure/scale.sh` existe por esto: después de escalar, envía peticiones de calentamiento hasta ver respuestas de las
  N réplicas, y solo entonces se lanza JMeter.

## 6. Health checks

Hay tres niveles distintos, y conviene no confundirlos en la tesis.

### 6.1 Health Check API (Spring Boot Actuator)

- `/actuator/health` está expuesto en:
  - el gateway (`health,info,metrics,prometheus,gateway`);
  - notification-service (`health,info,metrics,prometheus`);
  - discovery-service (tiene Actuator).

  El plan de JMeter consulta la salud del gateway antes de la carga.
- `management.health.mail.enabled=false` en notification-service: la salud **no** incluye el SMTP. Si Mailpit cae,
  la réplica sigue reportando `UP` y las peticiones responden 503 (sección 8).
- Con el perfil `circuitbreaker`, el gateway publica además el estado del circuito en `/actuator/health`
  (`register-health-indicator: true`).

### 6.2 Salud en Eureka

- Los clientes **no** tienen `eureka.client.healthcheck.enabled=true`.
- Para Eureka, una instancia está `UP` mientras envíe latidos: refleja que el proceso vive, no el resultado de
  `/actuator/health`.

### 6.3 Probes de la plataforma (Azure Container Apps)

- Container Apps reinicia el contenedor si falla el *liveness probe* y lo saca del ingress si falla el *readiness*.
- La evidencia del despliegue (`az containerapp show`) registra qué probes quedaron activas en cada app.
- Estas probes protegen la **capa 1** de balanceo (ingress → gateway). La **capa 2** (gateway → notification) depende
  de Eureka (6.2), no de las probes.

## 7. Circuit Breaker, Fallback y TimeLimiter (Resilience4j)

Solo se activa con el perfil `circuitbreaker` del gateway. La escalera de carga se mide **sin** él, para no mezclar
el efecto del patrón con la línea base.

| Parámetro | Valor |
|---|---|
| Ventana | por conteo, últimas **10** llamadas (mínimo 5 para decidir) |
| Umbral | **≥ 50 %** de fallas → ABIERTO |
| Tiempo abierto | **10 s** rechazando sin llamar al servicio; luego SEMIABIERTO con 2 llamadas de prueba |
| Cuenta como falla | respuestas 500/503 y llamadas que superan el **TimeLimiter de 3 s** |
| Fallback | `forward:/fallback/notifications` → `FallbackController` responde 503 inmediato |

Demo y evidencia: [`RESILIENCIA.md`](RESILIENCIA.md).

## 8. Timeouts y manejo de errores en el envío

- El SMTP tiene timeouts de **5 s** de conexión, lectura y escritura (`spring.mail.properties.mail.smtp.*timeout`).
  Un SMTP lento no deja hilos colgados indefinidamente.
- `NotificationServiceSmtpImpl` captura `MailException`/`MessagingException`, incrementa
  `notifications.failed` y responde **503**. Si falta el email o el tipo de documento es inválido, responde **400**.
- **No hay cola ni reintento.** La entrega es síncrona: un 200 significa que el SMTP aceptó el correo, y un 503
  significa que esa notificación no se envió. Esta es la diferencia de fondo con la arquitectura por eventos, donde el
  mensaje queda en Kafka y se reintenta.

## 9. Observabilidad

- Micrometer con registro Prometheus en notification-service:
  - contadores `notifications.sent` y `notifications.failed`;
  - tiempos `notifications.smtp.send` y `notifications.document.generate`, con percentiles p50/p95/p99.
- Los logs de consola de cada app se guardan tal cual con `az containerapp logs show` en la evidencia de las pruebas.

## 10. Escalado horizontal

- `notification-service` es **sin estado**: no guarda nada entre peticiones. Por eso se puede replicar libremente;
  cada réplica nueva se registra en Eureka y empieza a recibir carga.
- `gateway` también es sin estado y escala detrás del ingress de Container Apps.
- `discovery-service` y `config-service` corren con **1 réplica**. Si Eureka cae:
  - el gateway sigue usando su copia del registro (caché local), así que el tráfico continúa;
  - las réplicas nuevas no se pueden descubrir.

  Si Config cae, las réplicas nuevas arrancan con la configuración local (`optional:`).
- Topologías medidas: 1-1, 2-2 y 3-6 (gateway-notification). Ver [`diagramas/05-topologias.png`](diagramas/05-topologias.png)
  y los resultados en [`jmeter/escalera/configuracion-servicios/`](jmeter/escalera/configuracion-servicios/README.md).

## 11. Redundancia: ¿sirve tener más réplicas de discovery, gateway o config?

Análisis hecho después de la escalera, con la configuración actual del código y del despliegue.

| Componente | ¿Más réplicas dan redundancia hoy? | Por qué |
|---|---|---|
| **gateway** | **Sí** | Es sin estado. El ingress externo de Container Apps reparte entre sus réplicas y deja de enviar tráfico a una que no pasa las probes. Si una réplica cae, se pierden solo las peticiones que estaba atendiendo en ese momento. Las topologías 2-2 y 3-6 ya corren con 2 y 3 gateways. |
| **Spring Cloud LoadBalancer** | No aplica | No es un servicio: es una librería dentro de cada gateway. Su redundancia es la del gateway. Sin filtro `Retry`, si elige una réplica muerta de notification, la petición falla (sección 5). |
| **notification-service** | **Sí, con una ventana de errores** | Es sin estado y el gateway reparte entre todas las réplicas registradas. Si una cae, las demás siguen atendiendo. Pero durante ~40–140 s el gateway puede seguir eligiéndola, y esas peticiones se pierden (evidencia en la sección 5). |
| **discovery-service (Eureka)** | **No, tal como está** | Ver abajo. |
| **config-service** | **Sí** | Es sin estado: cada réplica clona el mismo repo de Git, y el ingress interno reparte entre ellas. Además, el cliente solo lo usa al arrancar, y con `optional:` arranca aunque no responda. |
| **mailpit (SMTP)** | No | Es una sola réplica con almacenamiento en memoria. Si cae, notification responde 503 y esas notificaciones se pierden. Es el punto único de falla del envío. |

### Por qué subir las réplicas de discovery-spring-cloud no da redundancia

- Cada réplica sería un Eureka **independiente**. El código tiene `register-with-eureka=false` y `fetch-registry=false`,
  y no declara peers, así que las réplicas no se replican entre sí.
- Los clientes llegan a Eureka por el ingress interno de Container Apps, que reparte cada petición a cualquier réplica.
  Por eso cada instancia de notification se registraría y enviaría sus latidos a réplicas distintas, según le toque.
- Cada Eureka tendría un registro **parcial y distinto**. El gateway leería a veces uno y a veces otro: vería un
  subconjunto cambiante de réplicas, y algunas se expulsarían por "falta de latidos" que en realidad llegaron a la otra
  réplica.
- Resultado: más inestabilidad, no más disponibilidad.

**Cómo sería la redundancia real de Eureka (no implementada):**

1. Desplegar dos apps distintas, por ejemplo `discovery-1` y `discovery-2`. Las réplicas de una misma app no se pueden
   direccionar una por una, así que cada peer necesita su propia URL.
2. En cada Eureka, activar `register-with-eureka=true` y `fetch-registry=true`, con
   `defaultZone=<url del otro peer>`. Así se replican entre sí (*peer awareness*).
3. En los clientes, usar `URL_EUREKA_SERVER=<url-1>,<url-2>`. El cliente usa la primera y, si falla, pasa a la siguiente.

### Qué pasa hoy si Eureka cae

- **El tráfico sigue.** Cada gateway conserva su copia del registro (caché local) y sigue repartiendo entre las
  réplicas que ya conocía.
- **No se descubren réplicas nuevas**, y las que mueren no se quitan. Un escalado o un reinicio durante la caída deja
  al gateway con una lista vieja.
- Container Apps reinicia el contenedor (min 1 réplica). El registro se reconstruye solo en ≤ 30 s: cuando un cliente
  envía un latido y recibe 404 (instancia desconocida), se vuelve a registrar.
- Con `enable-self-preservation=false`, al volver Eureka no conserva entradas viejas.

**En resumen:** la redundancia de esta arquitectura está en las capas sin estado (gateway, notification, config).
Eureka y Mailpit son puntos únicos. Eureka degrada de forma suave gracias a la caché del cliente. Mailpit no: si cae,
se pierden notificaciones.

