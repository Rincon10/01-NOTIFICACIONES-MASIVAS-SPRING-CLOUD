# Despliegue en Azure Container Apps (con Mailpit)

Mismo entorno que el benchmark de la tesis: Azure Container Registry (ACR) + Azure Container Apps (ACA),
contenedores de 0.5 vCPU / 1 GiB. Se asume un grupo de recursos `$RG`, un registro `$ACR` y un
environment `$ENV` ya creados (se pueden reutilizar los de DOCUMENT-NOTIFICATION-SYSTEM).

```bash
RG=rg-notificaciones; ACR=<registro>; ENV=<environment>
ENV_ID=$(az containerapp env show -g $RG -n $ENV --query id -o tsv)
```

## 1. Imagenes

```bash
for s in 01-discovery-service 02-api-gateway-service 03-config-service 04-notification-service; do
  az acr build -r $ACR -t sc/$s:latest ./$s
done
```

## 2. Mailpit

```bash
sed "s#<ENVIRONMENT_ID>#$ENV_ID#" azure/mailpit.yaml > /tmp/mailpit.yaml
az containerapp create -g $RG -n mailpit --yaml /tmp/mailpit.yaml
```

## 3. Discovery y Config (ingress interno)

```bash
COMMON="-g $RG --environment $ENV --registry-server $ACR.azurecr.io --cpu 0.5 --memory 1Gi"
az containerapp create $COMMON -n discovery-service --image $ACR.azurecr.io/sc/01-discovery-service:latest \
  --ingress internal --target-port 8761 --min-replicas 1 --max-replicas 1
az containerapp create $COMMON -n config-service --image $ACR.azurecr.io/sc/03-config-service:latest \
  --ingress internal --target-port 8888 --min-replicas 1 --max-replicas 1 \
  --env-vars CONFIG_GIT_LABEL=master
```

## 4. Notification service y Gateway

```bash
az containerapp create $COMMON -n notification-service --image $ACR.azurecr.io/sc/04-notification-service:latest \
  --ingress internal --target-port 8080 --min-replicas 1 --max-replicas 1 \
  --env-vars PORT=8080 SPRING_PROFILES_ACTIVE=prod \
    CONFIG_SERVER_URL=http://config-service URL_EUREKA_SERVER=http://discovery-service/eureka \
    MAIL_PROVIDER=smtp MAIL_HOST=mailpit MAIL_PORT=1025

az containerapp create $COMMON -n api-gateway-service --image $ACR.azurecr.io/sc/02-api-gateway-service:latest \
  --ingress external --target-port 8090 --min-replicas 1 --max-replicas 1 \
  --env-vars URL_EUREKA_SERVER=http://discovery-service/eureka
```

> **Eureka en ACA:** cada replica se registra con su IP (`EUREKA_PREFER_IP=true`). Si el gateway
> no logra alcanzar esas IPs (errores de conexion en los logs), usar el balanceo propio de ACA:
> `az containerapp update -g $RG -n api-gateway-service --set-env-vars NOTIFICATION_URI=http://notification-service`.
> Documentar en la tesis cual de los dos modos se uso, porque cambia quien balancea.

## 5. Topologias del benchmark

```bash
# N1: gateway 1, notification 1 | N2: 2 y 2 | N3: 3 y 6
az containerapp update -g $RG -n notification-service --min-replicas 2 --max-replicas 2
az containerapp update -g $RG -n api-gateway-service  --min-replicas 2 --max-replicas 2
```

Esperar a que las replicas esten `Running` y registradas en Eureka antes de lanzar la carga
(ver [BENCHMARK-COMPARATIVO.md](BENCHMARK-COMPARATIVO.md)).

## 6. Limpieza

```bash
az containerapp delete -g $RG -n mailpit -y   # y el resto de apps al terminar las pruebas
```
