#!/usr/bin/env bash
# Despliega (o actualiza) la arquitectura Spring Cloud en Azure Container Apps, en el MISMO environment
# que DOCUMENT-NOTIFICATION-SYSTEM, para compartir region, Mailpit y recursos con la arquitectura de eventos.
#
# Uso (desde la raiz del repo, con `az login` hecho):
#   ./azure/deploy.sh                       # todo con los defaults
#   RG=dns-student-rg ENV=<environment> ACR=<registro> LB_MODE=eureka ./azure/deploy.sh
#
# Variables:
#   RG               grupo de recursos                    (default: dns-student-rg)
#   ENV              environment de Container Apps        (default: el primero del grupo)
#   ACR              Azure Container Registry             (default: el primero del grupo)
#   TAG              tag de las imagenes                  (default: 1.0)
#   LB_MODE          eureka | aca                         (default: eureka; ver "Balanceo" abajo)
#   CONFIG_GIT_LABEL rama del repo de config              (default: master; antes del merge: feature/mailpit-smtp)
#   SKIP_BUILD=1     no reconstruye imagenes (solo actualiza apps)
#
# Balanceo de carga, dos capas:
#   JMeter -> ingress de ACA -> replicas de api-gateway-service           (siempre ACA)
#   gateway -> replicas de notification-service:
#     LB_MODE=eureka : Spring Cloud LoadBalancer con el registro de Eureka (lb://notification-service). Es la
#                      arquitectura que describe la tesis. Requiere que el gateway alcance la IP de cada replica.
#     LB_MODE=aca    : el gateway llama http://notification-service y balancea el ingress interno de ACA.
#                      Plan B si las IPs registradas en Eureka no son alcanzables. Hay que declararlo en la tesis.
#   La prueba de humo final muestra que replica atendio cada peticion, asi que confirma cual capa funciona.
set -euo pipefail
cd "$(dirname "$0")/.."

RG="${RG:-dns-student-rg}"
ENV="${ENV:-$(az containerapp env list -g "$RG" --query '[0].name' -o tsv)}"
ACR="${ACR:-$(az acr list -g "$RG" --query '[0].name' -o tsv)}"
TAG="${TAG:-1.0}"
# Nombres propios de las apps: el environment es compartido con la arquitectura de eventos, que ya tiene una
# app "notification-service". Las imagenes llevan el sufijo -spring-cloud para identificarlas en el registro.
DS_APP="${DS_APP:-discovery-spring-cloud}"; CS_APP="${CS_APP:-config-spring-cloud}"
NT_APP="${NT_APP:-notification-spring-cloud}"; GW_APP="${GW_APP:-gateway-spring-cloud}"
MAIL_FROM="${MAIL_FROM:-prueba-springcloud@gmail.com}"
LB_MODE="${LB_MODE:-eureka}"
CONFIG_GIT_LABEL="${CONFIG_GIT_LABEL:-master}"
[ -n "$ENV" ] || { echo "No hay environment de Container Apps en $RG (defina ENV)"; exit 1; }
[ -n "$ACR" ] || { echo "No hay Container Registry en $RG (defina ACR)"; exit 1; }
SERVER="$ACR.azurecr.io"
ENV_ID=$(az containerapp env show -g "$RG" -n "$ENV" --query id -o tsv)
DOMAIN=$(az containerapp env show -g "$RG" -n "$ENV" --query properties.defaultDomain -o tsv)
echo "== RG=$RG ENV=$ENV ($DOMAIN) ACR=$SERVER TAG=$TAG LB_MODE=$LB_MODE CONFIG_GIT_LABEL=$CONFIG_GIT_LABEL"

# --- 1. Imagenes ------------------------------------------------------------
# Se construyen en local y se suben con docker push: la suscripcion de estudiante no permite az acr build
# (TasksOperationsNotAllowed). Requiere Docker Desktop abierto.
if [ "${SKIP_BUILD:-0}" != 1 ]; then
  az acr login --name "$ACR"
  for s in 01-discovery-service 02-api-gateway-service 03-config-service 04-notification-service; do
    img="${s#0?-}-spring-cloud:$TAG"
    echo "-- build y push $img"
    docker build --no-cache -t "$img" -f "$s/Dockerfile" "$s"
    docker tag "$img" "$SERVER/$img"
    docker push "$SERVER/$img"
  done
fi

exists() { az containerapp show -g "$RG" -n "$1" --query name -o tsv >/dev/null 2>&1; }

# crea la app o, si ya existe, actualiza imagen y variables
# uso: upsert <app> <imagen> <ingress internal|external> <target-port> <env-vars...>
upsert() {
  local app=$1 image=$2 ingress=$3 port=$4; shift 4
  if exists "$app"; then
    echo "-- update $app"
    az containerapp update -g "$RG" -n "$app" --image "$SERVER/$image-spring-cloud:$TAG" --set-env-vars "$@" -o none
  else
    echo "-- create $app"
    az containerapp create -g "$RG" -n "$app" --environment "$ENV" \
      --image "$SERVER/$image-spring-cloud:$TAG" --registry-server "$SERVER" \
      --cpu 0.5 --memory 1Gi --min-replicas 1 --max-replicas 1 \
      --ingress "$ingress" --target-port "$port" --env-vars "$@" -o none
  fi
}

# --- 2. Mailpit (se reutiliza el del environment si ya existe) ---------------
if exists mailpit; then
  echo "-- mailpit ya existe en $ENV: se reutiliza (mismo sumidero que la arquitectura de eventos)"
else
  sed "s#<ENVIRONMENT_ID>#$ENV_ID#" azure/mailpit.yaml > "${TMPDIR:-/tmp}/mailpit.yaml"
  az containerapp create -g "$RG" -n mailpit --yaml "${TMPDIR:-/tmp}/mailpit.yaml" -o none
fi

# --- 3. Infraestructura Spring Cloud -----------------------------------------
upsert "$DS_APP" discovery-service internal 8761 PORT=8761
upsert "$CS_APP" config-service internal 8888 PORT=8888 CONFIG_GIT_LABEL="$CONFIG_GIT_LABEL"

# --- 4. Servicios -------------------------------------------------------------
# Eureka se consulta por HTTPS con el FQDN interno. Por http, el cliente de Eureka (Apache HttpClient 5.4) envia
# "Upgrade: TLS/1.2" en los GET y el ingress de Container Apps responde 403: el gateway no obtiene el registro.
EUREKA_URL="https://$DS_APP.internal.$DOMAIN/eureka"
upsert "$NT_APP" notification-service internal 8080 \
  PORT=8080 SPRING_PROFILES_ACTIVE=prod \
  CONFIG_SERVER_URL="http://$CS_APP" URL_EUREKA_SERVER="$EUREKA_URL" \
  MAIL_PROVIDER=smtp MAIL_HOST=mailpit MAIL_PORT=1025 MAIL_SMTP_AUTH=false MAIL_SMTP_STARTTLS_ENABLE=false \
  MAIL_FROM="$MAIL_FROM"

if [ "$LB_MODE" = aca ]; then NOTIF_URI="http://$NT_APP"; else NOTIF_URI=lb://notification-service; fi
upsert "$GW_APP" api-gateway-service external 8090 \
  PORT=8090 URL_EUREKA_SERVER="$EUREKA_URL" NOTIFICATION_URI="$NOTIF_URI"

# --- 5. URLs para JMeter --------------------------------------------------------
GW="https://$(az containerapp show -g "$RG" -n "$GW_APP" --query properties.configuration.ingress.fqdn -o tsv)"
MP="https://$(az containerapp show -g "$RG" -n mailpit --query properties.configuration.ingress.fqdn -o tsv)"
ENV_FILE=docs/jmeter/escalera/azure.env
cat > "$ENV_FILE" <<EOF
# Generado por azure/deploy.sh el $(date -Iseconds). Uso: ENV_FILE=azure.env ./run-escalon.sh <topologia> <jmx>
BASE_URL=$GW
MP=$MP
AZ_RG=$RG
GW_APP=$GW_APP
NT_APP=$NT_APP
LB_MODE=$LB_MODE
IMAGE_TAG=$TAG
EOF
echo "-- URLs escritas en $ENV_FILE"; cat "$ENV_FILE"

# --- 6. Prueba de humo ------------------------------------------------------------
echo "-- prueba de humo (Eureka tarda ~30-60 s en tener las instancias; se reintenta)"
for i in $(seq 1 20); do
  body=$(curl -s -m 30 -X POST "$GW/api/notifications" -H 'Content-Type: application/json' \
    -d '{"email":"humo@springcloud.test","subject":"Prueba de humo","message":"deploy"}' -w ' HTTP:%{http_code}' || true)
  echo "   intento $i: $body"
  case "$body" in *HTTP:200*) echo "== OK: gateway -> notification -> Mailpit funciona con LB_MODE=$LB_MODE"; exit 0;; esac
  sleep 15
done
echo "!! La prueba de humo fallo. Revise: az containerapp logs show -g $RG -n $GW_APP --tail 50"
[ "$LB_MODE" = eureka ] && echo "   Si el gateway no conecta con las IPs de Eureka, repita con LB_MODE=aca SKIP_BUILD=1 ./azure/deploy.sh"
exit 1
