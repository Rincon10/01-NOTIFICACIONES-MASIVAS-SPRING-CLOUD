#!/usr/bin/env bash
# Cambia la topologia (replicas gateway-notification) y espera a que el balanceador las use TODAS.
#
# Uso:  ./azure/scale.sh <1-1|2-2|3-6>        (RG y la URL del gateway se toman de docs/jmeter/escalera/azure.env)
#
# Por que no basta con `az containerapp update`: las replicas nuevas tardan en arrancar, registrarse en
# Eureka y entrar al cache del gateway (5 s). Si se lanza JMeter antes, el balanceo reparte entre menos
# replicas de las que dice la topologia. Este script envia peticiones de calentamiento por el gateway hasta
# ver respuestas de N replicas distintas de notification-service (campo "instance" de la respuesta).
set -euo pipefail
cd "$(dirname "$0")/.."
TOPO="${1:?topologia: 1-1, 2-2 o 3-6}"
GW_N="${TOPO%-*}"; NT_N="${TOPO#*-}"
ENV_FILE="docs/jmeter/escalera/azure.env"
[ -f "$ENV_FILE" ] && . "$ENV_FILE"
RG="${RG:-${AZ_RG:-dns-student-rg}}"
GW_APP="${GW_APP:-gateway-spring-cloud}"; NT_APP="${NT_APP:-notification-spring-cloud}"
: "${BASE_URL:?defina BASE_URL o ejecute antes ./azure/deploy.sh}"
PY="${PYTHON:-$(python3 -c "" 2>/dev/null && echo python3 || echo python)}"

echo "== topologia $TOPO: api-gateway-service=$GW_N notification-service=$NT_N"
az containerapp update -g "$RG" -n "$GW_APP" --min-replicas "$GW_N" --max-replicas "$GW_N" -o none
az containerapp update -g "$RG" -n "$NT_APP" --min-replicas "$NT_N" --max-replicas "$NT_N" -o none

echo "-- esperando replicas Running"
for i in $(seq 1 40); do
  g=$(az containerapp replica list -g "$RG" -n "$GW_APP" --query "length([?properties.runningState=='Running'])" -o tsv 2>/dev/null || echo 0)
  n=$(az containerapp replica list -g "$RG" -n "$NT_APP" --query "length([?properties.runningState=='Running'])" -o tsv 2>/dev/null || echo 0)
  echo "   gateway $g/$GW_N  notification $n/$NT_N"
  [ "$g" -ge "$GW_N" ] && [ "$n" -ge "$NT_N" ] && break
  sleep 15
done

echo "-- calentamiento: hasta ver $NT_N replicas distintas de notification-service detras del gateway"
for round in $(seq 1 20); do
  seen=$(for k in $(seq 1 $((NT_N * 10))); do
           curl -s -m 30 -X POST "$BASE_URL/api/notifications" -H 'Content-Type: application/json' \
             -d '{"email":"calentamiento@springcloud.test","subject":"warmup","message":"warmup"}'; echo
         done | $PY -c 'import sys,json
s=set()
for l in sys.stdin:
    try: s.add(json.loads(l)["instance"])
    except Exception: pass
print(len(s), " ".join(sorted(s)))')
  echo "   ronda $round: ${seen}"
  [ "${seen%% *}" -ge "$NT_N" ] && { echo "== listo: el balanceador reparte entre $NT_N replicas. Lance la escalera."; exit 0; }
  sleep 15
done
echo "!! El gateway solo reparte entre ${seen%% *} de $NT_N replicas. Revise Eureka/LB_MODE antes de medir."
exit 1
