# Escalera de pruebas: topologías × tamaños (Spring Cloud)

Misma escalera que [DOCUMENT-NOTIFICATION-SYSTEM](https://github.com/Rincon10/DOCUMENT-NOTIFICATION-SYSTEM/tree/master/docs/jmeter/escalera)
(arquitectura por eventos), adaptada a la arquitectura de **microservicios síncronos**: la carga entra por
`api-gateway-service`, que balancea entre las réplicas de `notification-service` registradas en Eureka, y
cada réplica envía el correo por SMTP a Mailpit **antes** de responder.

Los `.jmx` de esta carpeta son copias de [`../send-notification.jmx`](../send-notification.jmx) con los hilos y
loops fijados por defecto, así que se abren directo en la GUI o se lanzan con [`run-escalon.sh`](run-escalon.sh)
sin `-J`. Siguen aceptando `-JbaseUrl`, `-Jthreads`, etc. para sobreescribir. Los cuatro planes se generaron
desde una sola plantilla y solo difieren en `threads`, `rampUp` y `loops`.

## Tamaños

| Plan | Total | `threads` | `rampUp` | `loops` | Qué mide |
|---|---|---|---|---|---|
| `01-500-send-notification.jmx` | 500 | 10 | 20 s | 50 | Línea base de latencia con contenedores calientes |
| `02-2000-send-notification.jmx` | 2000 | 20 | 40 s | 100 | Concurrencia real sostenida |
| `03-5000-send-notification.jmx` | 5000 | 25 | 60 s | 200 | Presión sobre gateway, Eureka y SMTP |
| `04-20000-send-notification.jmx` | 20000 | 40 | 120 s | 500 | Techo. Exige `MP_MAX_MESSAGES ≥ 30000` en Mailpit |

Los hilos, la rampa y los loops son **los mismos de la escalera de eventos**, para que las tablas sean comparables.
Fijos en todos: `thinkTime=0`, `connectTimeout=10000`, `responseTimeout=60000`. Heap de JMeter:
`export HEAP="-Xms1g -Xmx2g"` (el script ya lo hace).

### La petición

```http
POST ${BASE_URL}/api/notifications
Content-Type: application/json

{
  "email": "cliente${__counter(FALSE,)}@mailpit.test",
  "subject": "Notificacion de factura",
  "message": "Estimado cliente, su factura ... Referencia: ${__UUID()} ..."
}
```

- El contador global le da a **cada petición un destinatario distinto** (`cliente1@…`, `cliente2@…`). Así los
  duplicados se detectan en Mailpit agrupando por destinatario.
- Aserciones: código `200` y cuerpo con `Notification sent with message ID`. Un `503` significa que el SMTP
  rechazó el correo o no respondió. Un `5xx` del gateway significa que no había instancias de
  notification-service en Eureka.
- El `setUp` consulta `GET /actuator/health` del gateway con `continue`: si falla, queda registrado en el CSV
  pero la carga se ejecuta igual.

### Un CSV por corrida, abrible en Excel

El Summary Report de cada plan escribe su propio archivo, una fila por petición, sin pasar `-l`:

```
configuracion-servicios/<config>/<total>/<num>-<total>-<config>-<fecha>.csv
p. ej. configuracion-servicios/2-2/5000/03-5000-2-2-20261214-101500.csv
```

- `config` es la topología y el nombre de su carpeta (`-Jconfig=2-2`; por defecto `1-1`). Desde la GUI,
  cambia el valor por defecto de `config` antes de darle Start, o el archivo quedará como `1-1`.
- `resultsDir` cambia la carpeta base (`-JresultsDir=...`; por defecto `results`). `run-escalon.sh` la fija a
  `configuracion-servicios/`.
- El CSV trae `timeStamp, elapsed, label, responseCode, success, Latency, Connect, allThreads, ...`. En Excel,
  `elapsed` es la latencia en ms (`=PERCENTIL.INC(B:B;0,95)`) y `success` sirve para la tasa de error.

## Topologías

Notación `gateway-notification`. Eureka, Config y Mailpit quedan en una réplica en todas.

| Topología | gateway | notification | Equivalente en eventos | Nivel en el benchmark comparativo |
|---|---|---|---|---|
| **`1-1`** | 1 | 1 | `1-1-1` | N1 |
| **`2-2`** | 2 | 2 | `2-2-2` | N2 |
| **`3-6`** | 3 | 6 | `3-6-6` | N3 |

El gateway hace el papel de `document-service` (punto de entrada) y notification-service el de los
consumidores. Aquí no hay generator: el correo se arma y se envía en la misma petición.

### Diferencia clave frente a la arquitectura de eventos

En eventos, un `200` solo dice que el documento quedó registrado, y la entrega se mide después con el
**drenaje**. Aquí el envío es síncrono: cada `200` es un correo que el SMTP ya aceptó, así que el drenaje tras
JMeter debería ser casi 0 y **correos en Mailpit = respuestas 200**. Las cifras que separan las topologías son
la latencia (p95/p99) y el throughput del API. Los errores importan más que en eventos: un `503` es una
notificación **perdida**, porque nada la reintenta.

### Escalar entre topologías (Azure Container Apps)

```bash
RG=<grupo-de-recursos>

# 1-1
az containerapp update -g $RG -n api-gateway-service  --min-replicas 1 --max-replicas 1
az containerapp update -g $RG -n notification-service --min-replicas 1 --max-replicas 1
# 2-2
az containerapp update -g $RG -n api-gateway-service  --min-replicas 2 --max-replicas 2
az containerapp update -g $RG -n notification-service --min-replicas 2 --max-replicas 2
# 3-6
az containerapp update -g $RG -n api-gateway-service  --min-replicas 3 --max-replicas 3
az containerapp update -g $RG -n notification-service --min-replicas 6 --max-replicas 6

# Verificar antes de lanzar: todas Running y una sola revisión activa por app
az containerapp list -g $RG --query "[].{n:name, min:properties.template.scale.minReplicas, max:properties.template.scale.maxReplicas, s:properties.runningStatus}" -o table
```

Antes de cada escalón, espera a que la revisión vieja desaparezca y a que las réplicas nuevas estén **UP en
Eureka** (el gateway refresca el registro cada 5 s). Si hay menos instancias registradas que réplicas, el
gateway balancea entre menos de las que crees. `run-escalon.sh` las cuenta si defines `EUREKA_URL`.

**En local con docker compose** solo se escala notification-service (`NOTIFICATION_REPLICAS=6 docker compose up -d`),
porque el gateway publica el puerto 8090 en el host y no admite varias réplicas. Sirve para validar el flujo,
no para las cifras de la tesis.

## Correr

```bash
export PATH="/c/apache-jmeter-5.6.3/apache-jmeter-5.6.3/bin:$PATH"   # si jmeter no está en el PATH
cd docs/jmeter/escalera

# Local (docker compose up -d en la raíz del repo)
./run-escalon.sh 1-1 01-500-send-notification.jmx

# Azure
export BASE_URL=https://api-gateway-service.<env>.<region>.azurecontainerapps.io
export MP=https://mailpit.<env>.<region>.azurecontainerapps.io
./run-escalon.sh 1-1 01-500-send-notification.jmx
./run-escalon.sh 1-1 02-2000-send-notification.jmx
./run-escalon.sh 1-1 03-5000-send-notification.jmx
./run-escalon.sh 1-1 04-20000-send-notification.jmx
# escalar a 2-2, esperar a Eureka, repetir; luego 3-6
```

Variables opcionales del script: `BASE_URL`, `MP` (URL de Mailpit), `EUREKA_URL`, `MAIL_DOMAIN`, `HEAP`,
`RESULTS_DIR` y `NOTA` (texto libre que queda en la fila de `escalera.csv`).

Para las 3 repeticiones por celda que pide el [benchmark comparativo](../../BENCHMARK-COMPARATIVO.md), corre
cada escalón tres veces y anota `NOTA=rep1`, `rep2`, `rep3`. La fecha en el nombre del CSV evita sobrescribir.

## Qué anotar por corrida

`run-escalon.sh` deja una fila por escalón en
[`configuracion-servicios/escalera.csv`](configuracion-servicios/escalera.csv)
(`config,total,threads,loops,seg_jmeter,seg_drenaje,http_ok,codigos,correos,fecha,nota`), el reporte HTML en
`configuracion-servicios/<config>/<total>/report/index.html` y el `.jtl` crudo al lado. La tabla comparativa
de las tres topologías va en [`configuracion-servicios/README.md`](configuracion-servicios/README.md).

| Métrica | De dónde | Qué dice |
|---|---|---|
| Throughput API (req/s), p95, p99 | Reporte JMeter | Capacidad del camino gateway → notification → SMTP. **Aquí sí debe cambiar con la topología** |
| Errores por código | Script (`codigos`) | `503` = correos no enviados (pérdida); `5xx` del gateway = Eureka sin instancias |
| Correos en Mailpit vs `http_ok` | Script | **Deben ser iguales.** Más = el cliente cortó por timeout una petición que sí se envió |
| Segundos de drenaje | Script | Debe ser ~0. Si no lo es, Mailpit va atrasado o hubo timeouts |

Criterio para pasar al siguiente escalón: errores < 1 %, sin timeouts, p95 que no crezca más del doble y
`correos == total`.

**Validez del cliente.** Si el throughput del API sale igual en las tres topologías (como pasó en eventos), el
límite es JMeter y no el sistema. Para comprobarlo, repite el escalón de 20000 en `3-6` con el doble de hilos
(`-Jthreads=80 -Jloops=250`). Si el throughput no sube, el cuello está en el cliente: ver la sección 5 del
[benchmark comparativo](../../BENCHMARK-COMPARATIVO.md).
