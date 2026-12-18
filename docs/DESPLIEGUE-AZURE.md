# Despliegue en Azure Container Apps y pruebas en la nube

Se despliega en el **mismo environment de Container Apps** que DOCUMENT-NOTIFICATION-SYSTEM, para que las dos
arquitecturas compartan región, Mailpit, tamaño de contenedor (0.5 vCPU / 1 GiB) y cliente JMeter. Así las
tablas de la escalera se pueden comparar.

## Flujo completo

```bash
az login                                    # la sesión de Azure CLI vence a los 90 días sin uso

# 1. Desplegar o actualizar (build en ACR + apps + prueba de humo). Genera docs/jmeter/escalera/azure.env
CONFIG_GIT_LABEL=feature/mailpit-smtp ./azure/deploy.sh    # antes del merge del repo de config
# CONFIG_GIT_LABEL=master ./azure/deploy.sh                # después del merge

# 2. Por cada topología: escalar y esperar a que el balanceador reparta entre todas las réplicas
./azure/scale.sh 1-1

# 3. Correr la escalera contra el gateway en la nube
cd docs/jmeter/escalera
ENV_FILE=azure.env NOTA=rep1 ./run-escalon.sh 1-1 01-500-send-notification.jmx
ENV_FILE=azure.env NOTA=rep1 ./run-escalon.sh 1-1 02-2000-send-notification.jmx
ENV_FILE=azure.env NOTA=rep1 ./run-escalon.sh 1-1 03-5000-send-notification.jmx
ENV_FILE=azure.env NOTA=rep1 ./run-escalon.sh 1-1 04-20000-send-notification.jmx
cd ../../.. && ./azure/scale.sh 2-2      # y repetir; luego 3-6

# 4. Al terminar, volver a 1-1 (o a 0 réplicas) para no gastar crédito
./azure/scale.sh 1-1
```

Los parámetros de `deploy.sh` (`RG`, `ENV`, `ACR`, `TAG`, `LB_MODE`, `CONFIG_GIT_LABEL`, `SKIP_BUILD`) están
documentados en su cabecera. Por defecto usa el grupo `dns-student-rg` y el primer environment y ACR que
encuentre. Las imágenes se etiquetan con el commit de git, y `run-escalon.sh` guarda ese tag en cada fila de
`escalera.csv`: así cada resultado queda ligado a la versión exacta del código.

## Qué se despliega

| App | Ingress | Puerto | Réplicas |
|---|---|---|---|
| `api-gateway-service` | **externo** (es el balanceador y el único punto de entrada de JMeter) | 8090 | según topología |
| `notification-service` | interno | 8080 | según topología |
| `discovery-service` (Eureka) | interno | 8761 | 1 |
| `config-service` | interno | 8888 | 1 (lee el repo de config de GitHub, rama `CONFIG_GIT_LABEL`) |
| `mailpit` | UI externa, SMTP interno (1025) | 8025 | 1. **Se reutiliza** el del repo de eventos si ya existe en el environment |

## Balanceo de carga: dos capas

```
JMeter ──► ingress de ACA ──► api-gateway-service (1..3 réplicas)        capa 1: siempre la hace ACA
                                   │
                                   ▼  capa 2
            LB_MODE=eureka:  Spring Cloud LoadBalancer + Eureka (lb://notification-service)
            LB_MODE=aca:     ingress interno de ACA (http://notification-service)
                                   │
                                   ▼
                      notification-service (1..6 réplicas) ──SMTP──► mailpit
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

## Problemas conocidos

| Síntoma | Causa probable | Acción |
|---|---|---|
| Prueba de humo con 500/503 y `Connection refused`/timeout en logs del gateway | IP de Eureka no alcanzable entre apps | `LB_MODE=aca SKIP_BUILD=1 ./azure/deploy.sh` |
| `scale.sh` ve menos réplicas de las esperadas | Réplicas aún no registradas o revisión vieja viva | Esperar; `az containerapp revision list -g $RG -n notification-service -o table` |
| Correos < respuestas 200 | Mailpit lleno (`MP_MAX_MESSAGES`) | Subirlo en `azure/mailpit.yaml` |
| `AADSTS700082` en cualquier `az` | Sesión de Azure CLI vencida | `az login` |
