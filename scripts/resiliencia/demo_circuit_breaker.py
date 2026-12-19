"""Envia una notificacion cada 0,5 s al gateway y registra, por peticion, el codigo HTTP, la latencia,
quien respondio (notification-service o el fallback del gateway) y el estado del Circuit Breaker.

Uso: python demo_circuit_breaker.py <segundos> <archivo.csv>
"""
import csv
import json
import sys
import time
import urllib.error
import urllib.request

GW = "http://localhost:8090"
DURACION = float(sys.argv[1]) if len(sys.argv) > 1 else 60
SALIDA = sys.argv[2] if len(sys.argv) > 2 else "circuit-breaker.csv"


def estado_cb():
    try:
        with urllib.request.urlopen(GW + "/actuator/circuitbreakers", timeout=5) as r:
            cb = json.load(r)["circuitBreakers"]["notificationCB"]
            return cb["state"], cb["failureRate"], cb["notPermittedCalls"]
    except Exception:
        return "?", "?", "?"


def enviar(i):
    body = json.dumps({"email": f"cliente{i}@mailpit.test", "subject": "Demo CB", "message": "demo",
                       "documentType": "PDF"}).encode()
    req = urllib.request.Request(GW + "/api/notifications", data=body,
                                 headers={"Content-Type": "application/json"}, method="POST")
    t = time.time()
    try:
        with urllib.request.urlopen(req, timeout=15) as r:
            code, txt = r.status, r.read().decode()
    except urllib.error.HTTPError as e:
        code, txt = e.code, e.read().decode()
    except Exception as e:
        code, txt = 0, str(e)
    ms = int((time.time() - t) * 1000)
    return code, ms, "api-gateway-fallback" in txt


inicio = time.time()
filas = []
i = 0
_, _, rechazadas_prev = estado_cb()
print(f"{'t(s)':>5}  {'#':>3}  {'HTTP':>4}  {'ms':>5}  {'responde':<26} {'circuito':<10} {'fallas%':>7}  rechazadas")
while time.time() - inicio < DURACION:
    i += 1
    code, ms, fallback = enviar(i)
    state, rate, rejected = estado_cb()
    cortada = isinstance(rejected, int) and isinstance(rechazadas_prev, int) and rejected > rechazadas_prev
    rechazadas_prev = rejected
    if code == 200:
        fuente = "enviada"
    elif cortada:
        fuente = "CORTADA (circuito abierto)"
    elif fallback:
        fuente = "fallo en notification"
    else:
        fuente = f"error {code}"
    t = round(time.time() - inicio, 1)
    filas.append([t, i, code, ms, fuente, state, rate, rejected])
    print(f"{t:>5}  {i:>3}  {code:>4}  {ms:>5}  {fuente:<26} {state:<10} {rate:>7}  {rejected}", flush=True)
    time.sleep(0.5)

with open(SALIDA, "w", newline="", encoding="utf-8") as f:
    w = csv.writer(f)
    w.writerow(["t_seg", "peticion", "http", "latencia_ms", "responde", "estado_circuito", "tasa_fallas", "llamadas_rechazadas"])
    w.writerows(filas)

# Eventos del circuito (transiciones de estado) como evidencia
try:
    with urllib.request.urlopen(GW + "/actuator/circuitbreakerevents/notificationCB", timeout=5) as r:
        eventos = json.load(r)["circuitBreakerEvents"]
    with open(SALIDA.replace(".csv", "-eventos.json"), "w", encoding="utf-8") as f:
        json.dump(eventos, f, indent=1, ensure_ascii=False)
    print("\nTransiciones de estado del circuito:")
    for e in eventos:
        if e["type"] == "STATE_TRANSITION":
            print(f"  {e['creationTime'][11:23]}  {e['stateTransition']}")
except Exception as e:
    print("sin eventos:", e)

ok = sum(1 for r in filas if r[2] == 200)
fb = sum(1 for r in filas if r[4].startswith("CORTADA"))
err = sum(1 for r in filas if r[4] == "fallo en notification")
print(f"\nTotal {len(filas)}: {ok} enviadas, {err} fallaron en notification-service, {fb} cortadas por el circuito (fallback).")
print(f"Notificaciones perdidas: {len(filas) - ok} (el fallback no las guarda ni las reintenta).")
