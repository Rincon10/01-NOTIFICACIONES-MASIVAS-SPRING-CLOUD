# CLAUDE.md

Alternativa **microservicios síncronos (Spring Cloud)** del sistema de notificaciones masivas (tesis de maestría).
Alternativas hermanas: `02-NOTIFICACIONES-MASIVAS-SPRING-BATCH` (lotes) y `DOCUMENT-NOTIFICATION-SYSTEM` (eventos).

## Estructura
- `01-discovery-service` (Eureka, 8761), `02-api-gateway-service` (8090), `03-config-service` (8888),
  `04-notification-service` (envío SMTP/Mailpit o SNS). Cada carpeta es un proyecto Maven independiente (no hay pom raíz).
- Configuración remota en el repo hermano `01-NOTIFICACIONES-MASIVAS-SPRING-CLOUD-CONFIG`. Las propiedades remotas
  tienen prioridad sobre las locales, por eso allí se usan placeholders `${VAR:default}`.

## Build y pruebas (sin Docker)
- Java 21 y Maven. Compilar o probar cada servicio desde su carpeta: `mvn -B test`.
- `04-notification-service` prueba el envío real por SMTP con GreenMail (en memoria): no requiere Mailpit.
- Las pruebas desactivan Eureka y Config (`eureka.client.enabled=false`, `spring.cloud.config.enabled=false`).
- `03-config-service` se prueba con `-Dspring.profiles.active=native` si no hay acceso a GitHub.

## Ejecución completa
- `docker compose up --build -d` levanta Mailpit, Eureka, Config (perfil native), Gateway y notification-service.
- Escalar: `NOTIFICATION_REPLICAS=3 docker compose up -d`.
- Mailpit: UI/API en `:8025`, SMTP en `:1025`. Conteo: `GET /api/v1/messages?limit=1` → `total`. Vaciar: `DELETE /api/v1/messages`.

## Benchmark
- Protocolo: `docs/BENCHMARK-COMPARATIVO.md`.
- Escalera JMeter por topología (igual a la de DOCUMENT-NOTIFICATION-SYSTEM): `docs/jmeter/escalera/`.
  `./run-escalon.sh <1-1|2-2|3-6> <NN-total-send-notification.jmx>`; resultados en `configuracion-servicios/<topología>/<total>/`.
  Los 4 `.jmx` se generan desde una plantilla: si cambias uno, cambia los cuatro igual.
- Script genérico: `scripts/benchmark.sh <threads> <loops> <topologia> [rep]` (requiere `jmeter` y python).
- La carga entra SIEMPRE por el gateway (balanceador), nunca directo a notification-service. La respuesta trae
  `instance` (réplica) y `run-escalon.sh` deja `distribucion-instancias.txt` como evidencia del balanceo.
- Nube: `azure/deploy.sh` (build local + docker push, apps `*-spring-cloud`, prueba de humo, genera `docs/jmeter/escalera/azure.env`),
  `azure/scale.sh <1-1|2-2|3-6>` (escala y espera a que el gateway reparta entre todas), y luego
  `ENV_FILE=azure.env ./run-escalon.sh ...`. `LB_MODE=eureka|aca` decide quién balancea gateway → notification.
- Prueba local sin Docker: Eureka + gateway + réplicas con `--CONTAINER_APP_REPLICA_NAME=<nombre>` distinto + un SMTP.
- Distinguir siempre aceptación HTTP (JTL) de entrega final (Mailpit).
- Cada petición de carga genera y adjunta un PDF (`documentType`, igual que la arquitectura de eventos).
  `DOCUMENT_TYPE=NONE ./run-escalon.sh ...` mide sin documento. No quitar el base64 forzado del adjunto.

## Resiliencia
- Circuit Breaker de Resilience4j en el gateway, solo con el perfil `circuitbreaker` (`application-circuitbreaker.yml`,
  `FallbackController`). Sin perfil el gateway es el del benchmark: no activarlo por defecto.
- Demo y evidencia: `docs/RESILIENCIA.md`, `scripts/resiliencia/`, `docs/evidencias/circuit-breaker/`.

## Convenciones
- Commits solo a nombre del autor (Ivan Camilo Rincon), sin líneas Co-Authored-By.
- Trabajo en ramas `feature/*`; el autor hace el merge a `master`.
- Textos y documentación en español.
