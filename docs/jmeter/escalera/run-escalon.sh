#!/usr/bin/env bash
# Corre UN escalon de la escalera contra el gateway (local o Azure) y verifica la entrega en Mailpit.
#
# Uso:  ./run-escalon.sh <config> <jmx>
#   config : topologia en curso = nombre de la carpeta en configuracion-servicios/: 1-1, 2-2, 3-6
#            (replicas de api-gateway-service - replicas de notification-service)
#   jmx    : uno de los planes de esta carpeta, p. ej. 01-500-send-notification.jmx
#
# Ejemplo: ./run-escalon.sh 1-1 03-5000-send-notification.jmx
#          ENV_FILE=azure.env ./run-escalon.sh 2-2 04-20000-send-notification.jmx   # Azure (azure.env lo genera azure/deploy.sh)
#
# La carga SIEMPRE entra por el balanceador: BASE_URL es el api-gateway-service, nunca notification-service.
# Cada respuesta trae "instance" (replica que la atendio); el script reporta la distribucion para probar
# que el gateway reparte entre todas las replicas de la topologia.
#
# Que hace, en orden:
#   1. vacia Mailpit (cada escalon arranca con bandeja limpia)
#   2. cuenta las replicas de notification-service (Eureka en local con EUREKA_URL; az en Azure con AZ_RG)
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
# Entorno: local por defecto; ENV_FILE=azure.env para la nube (BASE_URL, MP, AZ_RG, LB_MODE, IMAGE_TAG)
if [ -n "${ENV_FILE:-}" ]; then
  case "$ENV_FILE" in /*) ;; *) ENV_FILE="$HERE/$ENV_FILE";; esac
  # shellcheck disable=SC1090
  . "$ENV_FILE"
fi
BASE_URL="${BASE_URL:-http://localhost:8090}"
MP="${MP:-http://localhost:8025}"
EUREKA_URL="${EUREKA_URL:-}"            # p. ej. http://localhost:8761 (en Azure el ingress de Eureka es interno)
MAIL_DOMAIN="${MAIL_DOMAIN:-springcloud.test}"
# Documento adjunto, como en la arquitectura de eventos: PDF (default), HTML o NONE (correo sin adjunto).
DOCUMENT_TYPE="${DOCUMENT_TYPE:-PDF}"
RESULTS_DIR="${RESULTS_DIR:-$HERE/configuracion-servicios}"
export HEAP="${HEAP:--Xms1g -Xmx2g}"
# python3 en Linux; "python" en Windows (Git Bash)
PY="${PYTHON:-$(python3 -c "" 2>/dev/null && echo python3 || echo python)}"

# total = threads x loops, leidos de los defaults del jmx
threads=$(grep -oE '__P\(threads,[0-9]+\)' "$HERE/$JMX" | grep -oE '[0-9]+')
loops=$(grep -oE '__P\(loops,[0-9]+\)' "$HERE/$JMX" | grep -oE '[0-9]+')
total=$((threads * loops))
OUT="$RESULTS_DIR/$CONFIG/$total"

mailpit_count() { curl -s -m 20 "$MP/api/v1/info" | $PY -c 'import json,sys; print(json.load(sys.stdin)["Messages"])' 2>/dev/null | tr -d '\r' || echo "-1"; }

echo "=== [$CONFIG] escalon $total ($threads hilos x $loops loops) -> $OUT ==="

if [ -n "${AZ_RG:-}" ] && command -v az >/dev/null; then
  inst=$(az containerapp replica list -g "$AZ_RG" -n "${NT_APP:-notification-spring-cloud}" --query "length([?properties.runningState=='Running'])" -o tsv 2>/dev/null || echo "?")
  echo "-- replicas Running de notification-service en Azure: $inst (esperadas: ${CONFIG#*-}); LB_MODE=${LB_MODE:-eureka}"
elif [ -n "$EUREKA_URL" ]; then
  inst=$(curl -s -m 10 -H 'Accept: application/json' "$EUREKA_URL/eureka/apps/NOTIFICATION-SERVICE" \
    | $PY -c 'import json,sys; i=json.load(sys.stdin)["application"]["instance"]; i=i if isinstance(i,list) else [i]; print(sum(1 for x in i if x["status"]=="UP"))' 2>/dev/null | tr -d '\r' || echo "?")
  echo "-- instancias UP de notification-service en Eureka: $inst (esperadas: ${CONFIG#*-})"
fi

echo "-- vaciando Mailpit"
curl -s -X DELETE "$MP/api/v1/messages" > /dev/null
# Solo se limpia lo que genera JMeter; capturas u otros archivos de la carpeta del escalon se conservan.
rm -rf "$OUT/report" "$OUT/results.jtl"; mkdir -p "$OUT"

start=$(date +%s)
jmeter -n -t "$HERE/$JMX" \
  -JbaseUrl="$BASE_URL" -JmailDomain="$MAIL_DOMAIN" -JdocumentType="$DOCUMENT_TYPE" \
  -Jconfig="$CONFIG" -JresultsDir="$RESULTS_DIR" -Jsample_variables=instance \
  -l "$OUT/results.jtl" -e -o "$OUT/report"
jm_end=$(date +%s)
echo "-- JMeter termino en $((jm_end - start)) s. Reporte: $OUT/report/index.html"
echo "   CSV para Excel: $(ls -t "$OUT"/*.csv 2>/dev/null | head -1)"

# Respuestas por codigo HTTP y por replica (solo las muestras de carga, no el health check).
# La distribucion por replica queda en <total>/distribucion-instancias.txt como evidencia del balanceo.
read -r ok codes ninst < <($PY - "$OUT/results.jtl" "$OUT/distribucion-instancias.txt" <<'PYCODE' | tr -d '\r'
import csv, sys, collections
codes, inst = collections.Counter(), collections.Counter()
ok = 0
with open(sys.argv[1], newline="") as f:
    for row in csv.DictReader(f):
        if row["label"] != "POST /api/notifications":
            continue
        codes[row["responseCode"]] += 1
        ok += row["success"] == "true"
        inst[row.get("instance") or "SIN_INSTANCIA"] += 1
total = sum(inst.values()) or 1
with open(sys.argv[2], "w") as out:
    out.write("replica,peticiones,porcentaje\n")
    for k, v in inst.most_common():
        out.write(f"{k},{v},{100 * v / total:.1f}\n")
real = [k for k in inst if k != "SIN_INSTANCIA"]
print(ok, ";".join(f"{k}:{v}" for k, v in sorted(codes.items())) or "-", len(real))
PYCODE
)
echo "-- respuestas HTTP: $codes  (exitosas: $ok / $total)"
echo "-- balanceo: $ninst replicas de notification-service atendieron peticiones (esperadas: ${CONFIG#*-})"
sed 's/^/   /' "$OUT/distribucion-instancias.txt"
if [ "$ninst" -lt "${CONFIG#*-}" ]; then
  echo "   !! el gateway no repartio entre todas las replicas: el escalon no representa la topologia $CONFIG"
fi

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
if [ "$got" -gt "$ok" ]; then echo "   !! Mailpit tiene $((got - ok)) correos mas que respuestas 200 (timeouts del cliente con envio ya hecho, o duplicados)"; fi
if [ "$ok" -lt "$total" ]; then echo "   !! PERDIDAS: $((total - ok)) peticiones sin 200. En esta arquitectura no hay reenvio automatico: esas notificaciones no se enviaron"; fi

# una linea por escalon para la tabla final
SUMMARY="$RESULTS_DIR/escalera.csv"
[ -f "$SUMMARY" ] || echo "config,total,threads,loops,seg_jmeter,seg_drenaje,http_ok,codigos,correos,replicas_atendieron,documento,lb_mode,imagen,fecha,nota" > "$SUMMARY"
echo "$CONFIG,$total,$threads,$loops,$((jm_end - start)),$((drain_end - jm_end)),$ok,$codes,$got,$ninst,$DOCUMENT_TYPE,${LB_MODE:-local},${IMAGE_TAG:-local},$(date +%Y-%m-%dT%H:%M:%S),${NOTA:-}" >> "$SUMMARY"
echo "-- fila agregada a $SUMMARY"
