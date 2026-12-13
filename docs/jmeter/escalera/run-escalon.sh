#!/usr/bin/env bash
# Corre UN escalon de la escalera contra el gateway (local o Azure) y verifica la entrega en Mailpit.
#
# Uso:  ./run-escalon.sh <config> <jmx>
#   config : topologia en curso = nombre de la carpeta en configuracion-servicios/: 1-1, 2-2, 3-6
#            (replicas de api-gateway-service - replicas de notification-service)
#   jmx    : uno de los planes de esta carpeta, p. ej. 01-500-send-notification.jmx
#
# Ejemplo: ./run-escalon.sh 1-1 03-5000-send-notification.jmx
#          BASE_URL=https://api-gateway-service.<env>.azurecontainerapps.io \
#          MP=https://mailpit.<env>.azurecontainerapps.io ./run-escalon.sh 2-2 04-20000-send-notification.jmx
#
# Que hace, en orden:
#   1. vacia Mailpit (cada escalon arranca con bandeja limpia)
#   2. verifica en Eureka cuantas instancias de notification-service hay (si EUREKA_URL esta definida)
#   3. lanza JMeter en modo CLI y genera el reporte HTML
#   4. espera a que Mailpit tenga == peticiones 200 (max 10 min). En esta arquitectura el envio es
#      sincrono, asi que el "drenaje" deberia ser ~0 s: cada 200 ya es un correo aceptado por el SMTP
#   5. cuenta respuestas por codigo HTTP: los 503 son correos que NO se enviaron y nadie reintenta
#
# Todo queda dentro del repo, en docs/jmeter/escalera/configuracion-servicios/:
#   configuracion-servicios/<config>/<total>/<num>-<total>-<config>-<fecha>.csv   una fila por peticion (abrir en Excel)
#   configuracion-servicios/<config>/<total>/results.jtl                         crudo de JMeter
#   configuracion-servicios/<config>/<total>/report/index.html                   reporte HTML
#   configuracion-servicios/escalera.csv                                         una fila por escalon (resumen)
#
# Criterio de exito del escalon: errores 0 %, p95 < 2x el escalon anterior, correos en Mailpit == total.
set -euo pipefail

CONFIG="${1:?config (p. ej. 1-1)}"
JMX="${2:?jmx (p. ej. 01-500-send-notification.jmx)}"

HERE="$(cd "$(dirname "$0")" && pwd)"
BASE_URL="${BASE_URL:-http://localhost:8090}"
MP="${MP:-http://localhost:8025}"
EUREKA_URL="${EUREKA_URL:-}"            # p. ej. http://localhost:8761 (en Azure el ingress de Eureka es interno)
MAIL_DOMAIN="${MAIL_DOMAIN:-mailpit.test}"
RESULTS_DIR="${RESULTS_DIR:-$HERE/configuracion-servicios}"
export HEAP="${HEAP:--Xms1g -Xmx2g}"
# python3 en Linux / Claude Code; "python" en Windows (Git Bash)
PY="${PYTHON:-$(python3 -c "" 2>/dev/null && echo python3 || echo python)}"

# total = threads x loops, leidos de los defaults del jmx
threads=$(grep -oE '__P\(threads,[0-9]+\)' "$HERE/$JMX" | grep -oE '[0-9]+')
loops=$(grep -oE '__P\(loops,[0-9]+\)' "$HERE/$JMX" | grep -oE '[0-9]+')
total=$((threads * loops))
OUT="$RESULTS_DIR/$CONFIG/$total"

mailpit_count() { curl -s -m 20 "$MP/api/v1/info" | $PY -c 'import json,sys; print(json.load(sys.stdin)["Messages"])' 2>/dev/null || echo "-1"; }

echo "=== [$CONFIG] escalon $total ($threads hilos x $loops loops) -> $OUT ==="

if [ -n "$EUREKA_URL" ]; then
  inst=$(curl -s -m 10 -H 'Accept: application/json' "$EUREKA_URL/eureka/apps/NOTIFICATION-SERVICE" \
    | $PY -c 'import json,sys; i=json.load(sys.stdin)["application"]["instance"]; i=i if isinstance(i,list) else [i]; print(sum(1 for x in i if x["status"]=="UP"))' 2>/dev/null || echo "?")
  echo "-- instancias UP de notification-service en Eureka: $inst (esperadas: ${CONFIG#*-})"
fi

echo "-- vaciando Mailpit"
curl -s -X DELETE "$MP/api/v1/messages" > /dev/null
# Solo se limpia lo que genera JMeter; capturas u otros archivos de la carpeta del escalon se conservan.
rm -rf "$OUT/report" "$OUT/results.jtl"; mkdir -p "$OUT"

start=$(date +%s)
jmeter -n -t "$HERE/$JMX" \
  -JbaseUrl="$BASE_URL" -JmailDomain="$MAIL_DOMAIN" \
  -Jconfig="$CONFIG" -JresultsDir="$RESULTS_DIR" \
  -l "$OUT/results.jtl" -e -o "$OUT/report"
jm_end=$(date +%s)
echo "-- JMeter termino en $((jm_end - start)) s. Reporte: $OUT/report/index.html"
echo "   CSV para Excel: $(ls -t "$OUT"/*.csv 2>/dev/null | head -1)"

# Respuestas por codigo HTTP (solo las muestras de carga, no el health check)
read -r ok codes < <($PY - "$OUT/results.jtl" <<'PYCODE'
import csv, sys, collections
c = collections.Counter()
ok = 0
with open(sys.argv[1], newline="") as f:
    for row in csv.DictReader(f):
        if row["label"] != "POST /api/notifications":
            continue
        c[row["responseCode"]] += 1
        ok += row["success"] == "true"
print(ok, " ".join(f"{k}:{v}" for k, v in sorted(c.items())) or "-")
PYCODE
)
echo "-- respuestas HTTP: $codes  (exitosas: $ok / $total)"

echo "-- esperando a que Mailpit registre los correos (== $ok exitosas, max 10 min)"
got=0; last=-1
for i in $(seq 1 40); do
  got=$(mailpit_count)
  echo "   t+$(( $(date +%s) - jm_end ))s  correos: $got / $ok"
  [ "$got" -ge "$ok" ] && break
  [ "$got" -eq "$last" ] && [ "$i" -gt 2 ] && break   # sincrono: si no avanza, no va a llegar mas
  last=$got; sleep 15
done
drain_end=$(date +%s)

echo "-- resumen"
curl -s "$MP/api/v1/info" | $PY -c 'import json,sys; d=json.load(sys.stdin); print("   Mailpit:", d["Messages"], "mensajes;", d["RuntimeStats"])' || true
echo "   drenaje: $((drain_end - jm_end)) s desde el fin de JMeter (esperado ~0 en envio sincrono); total escalon: $((drain_end - start)) s"
[ "$got" -gt "$ok" ] && echo "   !! Mailpit tiene $((got - ok)) correos mas que respuestas 200 (timeouts del cliente con envio ya hecho, o duplicados)"
[ "$ok" -lt "$total" ] && echo "   !! PERDIDAS: $((total - ok)) peticiones sin 200. En esta arquitectura no hay reenvio automatico: esas notificaciones no se enviaron"

# una linea por escalon para la tabla final
SUMMARY="$RESULTS_DIR/escalera.csv"
[ -f "$SUMMARY" ] || echo "config,total,threads,loops,seg_jmeter,seg_drenaje,http_ok,codigos,correos,fecha,nota" > "$SUMMARY"
echo "$CONFIG,$total,$threads,$loops,$((jm_end - start)),$((drain_end - jm_end)),$ok,$codes,$got,$(date +%Y-%m-%dT%H:%M:%S),${NOTA:-}" >> "$SUMMARY"
echo "-- fila agregada a $SUMMARY"
