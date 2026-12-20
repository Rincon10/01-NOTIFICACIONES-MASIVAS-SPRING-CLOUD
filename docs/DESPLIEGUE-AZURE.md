# Despliegue en Azure Container Apps y pruebas en la nube

Se despliega en el **mismo environment de Container Apps** que DOCUMENT-NOTIFICATION-SYSTEM, para que las dos
arquitecturas compartan región, Mailpit, tamaño de contenedor (0.5 vCPU / 1 GiB) y cliente JMeter. Así las
tablas de la escalera se pueden comparar.

Paso a paso con la captura de cada comando: [Paso a paso para despliegue de spring cloud en azure.docx](Paso%20a%20paso%20para%20despliegue%20de%20spring%20cloud%20en%20azure.docx).

Otros documentos relacionados:

- Evidencia del despliegue (salida de cada paso, logs, configuración de cada app, Mailpit y tiempos):
  [`evidencias/despliegue-azure-2026-12-19/`](evidencias/despliegue-azure-2026-12-19/tiempos.txt).
- Patrones de la arquitectura (Eureka, health checks, balanceo, config): [PATRONES.md](PATRONES.md).
- Diagramas: [diagramas/](diagramas/README.md).
- Resultados de la escalera: [configuracion-servicios/](jmeter/escalera/configuracion-servicios/README.md).

## Flujo completo

```bash
az login                                    # la sesión de Azure CLI vence a los 90 días sin uso
# Docker Desktop abierto: las imágenes se construyen en local (la suscripción no permite az acr build)

# 1. Desplegar o actualizar: build local + docker push + apps + prueba de humo. Genera docs/jmeter/escalera/azure.env
./azure/deploy.sh
# SKIP_BUILD=1 ./azure/deploy.sh            # solo actualiza las apps con las imágenes ya subidas

# 2. Por cada topología: escalar y esperar a que el balanceador reparta entre todas las réplicas
./azure/scale.sh 1-1

# 3. Correr la escalera contra el gateway en la nube
cd docs/jmeter/escalera
ENV_FILE=azure.env ./run-escalon.sh 1-1 01-500-send-notification.jmx
ENV_FILE=azure.env ./run-escalon.sh 1-1 02-2000-send-notification.jmx
ENV_FILE=azure.env ./run-escalon.sh 1-1 03-5000-send-notification.jmx
ENV_FILE=azure.env ./run-escalon.sh 1-1 04-20000-send-notification.jmx
cd ../../.. && ./azure/scale.sh 2-2      # y repetir; luego 3-6

# 4. Al terminar, apagar para no gastar crédito
for a in gateway-spring-cloud notification-spring-cloud config-spring-cloud discovery-spring-cloud; do
  az containerapp update -g dns-student-rg -n $a --min-replicas 0 --max-replicas 1
done
```

Los parámetros de `deploy.sh` están documentados en su cabecera:

- `RG`, `ENV`, `ACR`;
- `TAG` (por defecto `1.0`);
- `LB_MODE`, `CONFIG_GIT_LABEL`, `MAIL_FROM`;
- `SKIP_BUILD`;
- los nombres de las apps.

Por defecto usa el grupo `dns-student-rg` y el primer environment y ACR que encuentre.

## Estado actual y cómo volver a encender

Desde el 2026-12-20 las cuatro apps están en `--min-replicas 0 --max-replicas 1` para no consumir crédito
(evidencia: [`apagado-min-replicas-0.txt`](evidencias/despliegue-azure-2026-12-19/apagado-min-replicas-0.txt)).
Con mínimo 0, una app se apaga cuando no recibe tráfico. Para volver a medir hay que encenderlas en orden: primero
Eureka y Config, que las demás necesitan al arrancar.

```bash
for a in discovery-spring-cloud config-spring-cloud notification-spring-cloud gateway-spring-cloud; do
  az containerapp update -g dns-student-rg -n $a --min-replicas 1 --max-replicas 1
done
./azure/scale.sh 1-1      # espera a que el gateway vea la réplica antes de lanzar JMeter
```

## Comandos individuales (los que se ejecutaron el 2026-12-19)

```bash
az acr login --name dnsstudentacr
docker build --no-cache -t notification-service-spring-cloud:1.0 -f 04-notification-service/Dockerfile 04-notification-service
docker tag notification-service-spring-cloud:1.0 dnsstudentacr.azurecr.io/notification-service-spring-cloud:1.0
docker push dnsstudentacr.azurecr.io/notification-service-spring-cloud:1.0
# (igual para discovery-service, config-service y api-gateway-service)

R=dnsstudentacr.azurecr.io
EU=https://discovery-spring-cloud.internal.redbush-a66713c9.centralus.azurecontainerapps.io/eureka
az containerapp create -n discovery-spring-cloud -g dns-student-rg --environment dns-student-env \
  --image $R/discovery-service-spring-cloud:1.0 --registry-server $R --cpu 0.5 --memory 1Gi \
  --min-replicas 1 --max-replicas 1 --ingress internal --target-port 8761 --env-vars PORT=8761
az containerapp create -n config-spring-cloud -g dns-student-rg --environment dns-student-env \
  --image $R/config-service-spring-cloud:1.0 --registry-server $R --cpu 0.5 --memory 1Gi \
  --min-replicas 1 --max-replicas 1 --ingress internal --target-port 8888 --env-vars PORT=8888 CONFIG_GIT_LABEL=master
az containerapp create -n notification-spring-cloud -g dns-student-rg --environment dns-student-env \
  --image $R/notification-service-spring-cloud:1.0 --registry-server $R --cpu 0.5 --memory 1Gi \
  --min-replicas 1 --max-replicas 1 --ingress internal --target-port 8080 \
  --env-vars PORT=8080 SPRING_PROFILES_ACTIVE=prod CONFIG_SERVER_URL=http://config-spring-cloud URL_EUREKA_SERVER=$EU \
    MAIL_PROVIDER=smtp MAIL_HOST=mailpit MAIL_PORT=1025 MAIL_SMTP_AUTH=false MAIL_SMTP_STARTTLS_ENABLE=false \
    MAIL_FROM=prueba-springcloud@gmail.com
az containerapp create -n gateway-spring-cloud -g dns-student-rg --environment dns-student-env \
  --image $R/api-gateway-service-spring-cloud:1.0 --registry-server $R --cpu 0.5 --memory 1Gi \
  --min-replicas 1 --max-replicas 1 --ingress external --target-port 8090 \
  --env-vars PORT=8090 URL_EUREKA_SERVER=$EU NOTIFICATION_URI=lb://notification-service

# prueba de humo
curl -s -X POST https://gateway-spring-cloud.redbush-a66713c9.centralus.azurecontainerapps.io/api/notifications \
  -H 'Content-Type: application/json' \
  -d '{"email":"humo@springcloud.test","subject":"Prueba de humo Spring Cloud","message":"Despliegue en Azure","documentType":"PDF"}'

# logs tal cual (máximo 300 líneas por consulta; --follow para verlos en vivo)
az containerapp logs show -n notification-spring-cloud -g dns-student-rg --type console --tail 300 --format text
```

## Qué se despliega

| App | Imagen | Ingress | Puerto | Réplicas |
|---|---|---|---|---|
| `gateway-spring-cloud` | `api-gateway-service-spring-cloud:1.0` | **externo** (único punto de entrada de JMeter) | 8090 | según topología |
| `notification-spring-cloud` | `notification-service-spring-cloud:1.0` | interno | 8080 | según topología |
| `discovery-spring-cloud` (Eureka) | `discovery-service-spring-cloud:1.0` | interno | 8761 | 1 |
| `config-spring-cloud` | `config-service-spring-cloud:1.0` | interno | 8888 | 1 (lee el repo de config de GitHub, rama `CONFIG_GIT_LABEL`) |
| `mailpit` | `axllent/mailpit` | UI externa, SMTP interno (1025) | 8025 | 1. **Se reutiliza** el del environment (compartido con eventos y batch) |

Notas sobre los nombres:

- Las imágenes llevan el sufijo `-spring-cloud` para identificar el proyecto en el registro compartido.
- Las apps también terminan en `-spring-cloud`, pero con nombre corto: Azure limita el nombre de una app a 32
  caracteres, y `notification-service-spring-cloud` tiene 33.
- Así no chocan con la app `notification-service` de la arquitectura de eventos.
- Eureka se consulta por **HTTPS** con su FQDN interno. Por http, el ingress responde 403 al cliente de Eureka. El
  detalle está en [PATRONES.md](PATRONES.md#2-service-registry-y-service-discovery-eureka).

## Balanceo de carga: dos capas

```
JMeter ──► ingress de ACA ──► gateway-spring-cloud (1..3 réplicas)        capa 1: siempre la hace ACA
                                   │
                                   ▼  capa 2
            LB_MODE=eureka:  Spring Cloud LoadBalancer + Eureka (lb://notification-service)
            LB_MODE=aca:     ingress interno de ACA (http://notification-spring-cloud)
                                   │
                                   ▼
                      notification-spring-cloud (1..6 réplicas) ──SMTP──► mailpit
```

- **La carga siempre entra por el gateway**, nunca directo a notification-service. Lo que se mide es la arquitectura
  completa: gateway, descubrimiento, balanceo y envío.
- **`LB_MODE=eureka` (por defecto)** es la arquitectura que describe la tesis: el gateway pregunta a Eureka por las
  instancias y reparte con round robin. Cada réplica se registra con su IP (`EUREKA_PREFER_IP=true`), así que el
  gateway tiene que poder alcanzar esa IP dentro del environment.
- **`LB_MODE=aca`** es el plan B, por si esas IPs no son alcanzables (la prueba de humo de `deploy.sh` falla con
  errores de conexión). En ese caso balancea ACA y Eureka queda solo como registro. Si se usa, hay que declararlo en la
  tesis, porque cambia quién balancea.
- **Evidencia del balanceo:** cada respuesta trae `"instance"`, el nombre de la réplica (`CONTAINER_APP_REPLICA_NAME`).
  `scale.sh` no da la topología por lista hasta ver responder a todas las réplicas, y `run-escalon.sh` deja por
  escalón un `distribucion-instancias.txt` con las peticiones que atendió cada réplica.

## Cliente JMeter

Correr JMeter desde el PC sobre Wi-Fi fue una limitación señalada por el jurado. Para la escalera final se
recomienda una VM pequeña o Azure Container Instances **en la misma región**, o Azure Load Testing (sección 5 de
[BENCHMARK-COMPARATIVO.md](BENCHMARK-COMPARATIVO.md)). `run-escalon.sh` solo necesita `bash`, `curl`, `python3`,
`jmeter` y, opcionalmente, `az`.

En la corrida del 2026-12-19 JMeter 5.6.3 (Java 21) se ejecutó desde el PC del autor por internet. Los tiempos
incluyen esa red: sirven para comparar topologías entre sí, y para comparar con eventos cuando el cliente es el mismo.

## Problemas conocidos

| Síntoma | Causa probable | Acción |
|---|---|---|
| Prueba de humo con 503 y `Request execution failure with status code 403` en los logs del gateway | El cliente de Eureka (Apache HttpClient 5.4) envía `Upgrade: TLS/1.2` en los GET por http y el ingress de ACA responde 403 | Usar Eureka por HTTPS: `URL_EUREKA_SERVER=https://discovery-spring-cloud.internal.<dominio>/eureka` (ya lo hace `deploy.sh`) |
| Prueba de humo con 500/503 y `Connection refused`/timeout en logs del gateway | IP de Eureka no alcanzable entre apps | `LB_MODE=aca SKIP_BUILD=1 ./azure/deploy.sh` |
| `scale.sh` ve menos réplicas de las esperadas | Réplicas aún no registradas o revisión vieja viva | Esperar; `az containerapp revision list -g $RG -n notification-spring-cloud -o table` |
| Correos < respuestas 200 | Mailpit lleno (`MP_MAX_MESSAGES`) | Subirlo en `azure/mailpit.yaml` |
| `AADSTS700082` en cualquier `az` | Sesión de Azure CLI vencida | `az login` |
