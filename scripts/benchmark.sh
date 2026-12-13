#!/usr/bin/env bash
# Una corrida del benchmark de la alternativa Spring Cloud (microservicios sincronos).
#
#   ./scripts/benchmark.sh <threads> <loops> <topologia> [repeticion]
#   GATEWAY_HOST=localhost GATEWAY_PORT=8090 MAILPIT_URL=http://localhost:8025 ./scripts/benchmark.sh 40 500 1-1-1 1
#
# Separa las dos mediciones que pide el jurado:
#   - aceptacion HTTP  -> archivo .jtl de JMeter (latencias, errores, throughput HTTP)
#   - entrega final    -> correos registrados en Mailpit y tiempo hasta el ultimo
set -euo pipefail
# python3 en Linux/Claude Code; "python" en Windows (Git Bash)
PY=${PYTHON:-$(python3 -c "" 2>/dev/null && echo python3 || echo python)}
THREADS=${1:?threads}; LOOPS=${2:?loops}; TOPO=${3:?topologia}; REP=${4:-1}
VOLUME=$((THREADS * LOOPS))
GATEWAY_HOST=${GATEWAY_HOST:-localhost}; GATEWAY_PORT=${GATEWAY_PORT:-8090}; PROTOCOL=${PROTOCOL:-http}
MAILPIT_URL=${MAILPIT_URL:-http://localhost:8025}
OUT=${OUT:-results/spring-cloud-results.csv}
JTL="results/jtl/$TOPO/$VOLUME/rep$REP.jtl"

mkdir -p "$(dirname "$OUT")" "$(dirname "$JTL")"; rm -f "$JTL"
[ -f "$OUT" ] || echo "fecha,arquitectura,topologia,volumen,repeticion,http_ok,http_error,jmeter_ms,mailpit_total,entrega_ms,correos_por_s" > "$OUT"

json() { $PY -c "import sys,json; print(json.load(sys.stdin)$1)"; }
now_ms() { $PY -c 'import time; print(int(time.time()*1000))'; }

curl -sf -X DELETE "$MAILPIT_URL/api/v1/messages" >/dev/null
T0=$(now_ms)
jmeter -n -t docs/jmeter/send-notification.jmx -JbaseUrl="$PROTOCOL://$GATEWAY_HOST:$GATEWAY_PORT" -JresultsDir=results \
  -Jthreads="$THREADS" -Jloops="$LOOPS" -JrampUp="${RAMPUP:-10}" -l "$JTL" >/dev/null
T_JM=$(now_ms)

LAST=-1
while :; do
  TOTAL=$(curl -sf "$MAILPIT_URL/api/v1/messages?limit=1" | json "['total']")
  [ "$TOTAL" -ge "$VOLUME" ] && break
  [ "$TOTAL" -eq "$LAST" ] && break
  LAST=$TOTAL; sleep 2
done
T1=$(now_ms)

read OK ERR < <($PY - "$JTL" <<'PY'
import csv, sys
ok = err = 0
with open(sys.argv[1]) as f:
    for row in csv.DictReader(f):
        if row.get("label") != "POST /api/notifications": continue
        if row.get("success") == "true": ok += 1
        else: err += 1
print(ok, err)
PY
)
RATE=$($PY -c "print(round($TOTAL*1000/max($T1-$T0,1),2))")
echo "$(date -Iseconds),spring-cloud,$TOPO,$VOLUME,$REP,$OK,$ERR,$((T_JM-T0)),$TOTAL,$((T1-T0)),$RATE" | tee -a "$OUT"
