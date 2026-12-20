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
  "email": "cliente${__counter(FALSE,)}@${MAIL_DOMAIN}",
  "subject": "Notificacion de factura",
  "documentType": "PDF",
  "message": "Estimado cliente, su factura ... Referencia: ${__UUID()} ..."
}
```

- `documentType` (variable `DOCUMENT_TYPE`, default `PDF`) hace que notification-service genere el documento y lo
  adjunte, igual que la arquitectura de eventos. `DOCUMENT_TYPE=HTML` adjunta HTML; `DOCUMENT_TYPE=NONE` envía el
  correo sin adjunto y sirve para medir cuánto cuesta generar el documento. La respuesta trae `documentId`.
- `MAIL_DOMAIN` lo pasa `run-escalon.sh` (por defecto `springcloud.test`, para distinguir en Mailpit los correos de
  esta arquitectura; en Azure el remitente es `prueba-springcloud@gmail.com`). Abierto en la GUI usa `mailpit.test`.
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

## Resultados en Azure (2026-12-19)

Las 12 corridas (3 topologías × 4 tamaños) están en [`configuracion-servicios/`](configuracion-servicios/README.md):
tabla comparativa, comparación con eventos, análisis y conclusión. Por escalón hay:

- el CSV de JMeter y su Excel (resumen, por segundo, réplicas, logs y capturas);
- el reporte HTML;
- los logs de Azure por réplica;
- las capturas de la consola de Git Bash, de Mailpit y del reporte.

Los comandos de despliegue, escalado y escalera, con capturas, están en el Word
[Paso a paso para despliegue de spring cloud en azure.docx](../../Paso%20a%20paso%20para%20despliegue%20de%20spring%20cloud%20en%20azure.docx).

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
RG=dns-student-rg

# 1-1
az containerapp update -g $RG -n gateway-spring-cloud      --min-replicas 1 --max-replicas 1
az containerapp update -g $RG -n notification-spring-cloud --min-replicas 1 --max-replicas 1
# 2-2
az containerapp update -g $RG -n gateway-spring-cloud      --min-replicas 2 --max-replicas 2
az containerapp update -g $RG -n notification-spring-cloud --min-replicas 2 --max-replicas 2
# 3-6
az containerapp update -g $RG -n gateway-spring-cloud      --min-replicas 3 --max-replicas 3
az containerapp update -g $RG -n notification-spring-cloud --min-replicas 6 --max-replicas 6

# Verificar antes de lanzar: todas Running y una sola revisión activa por app
az containerapp list -g $RG --query "[].{n:name, min:properties.template.scale.minReplicas, max:properties.template.scale.maxReplicas, s:properties.runningStatus}" -o table
```

Lo más simple es usar **`./azure/scale.sh <topología>`** (desde la raíz del repo). Hace estos `update`, espera a
que las réplicas estén Running y manda peticiones de calentamiento por el gateway hasta ver responder a **todas**
las réplicas de notification-service. Sin ese paso, el gateway puede estar repartiendo entre menos réplicas de las
que dice la topología, porque las nuevas tardan en registrarse en Eureka.

**Cuidado al cambiar de topología.** Cambiar `min/max` crea una revisión nueva y apaga las réplicas anteriores. Durante
unos 40 s, el gateway todavía puede enviarles peticiones por las cachés de Eureka: en la corrida del 2026-12-19 eso
produjo 9 HTTP 500 en el primer escalón de 3-6
([evidencia](configuracion-servicios/3-6/500-corrida-1-replicas-fantasma/README.md)). Espera ~60 s después de
`scale.sh` antes de medir, o repite el primer escalón.

**En local con docker compose** solo se escala notification-service (`NOTIFICATION_REPLICAS=6 docker compose up -d`),
porque el gateway publica el puerto 8090 en el host y no admite varias réplicas. Sirve para validar el flujo,
no para las cifras de la tesis.

## Correr

```bash
export PATH="/c/apache-jmeter-5.6.3/apache-jmeter-5.6.3/bin:$PATH"   # si jmeter no está en el PATH (JMeter 5.6.3, Java 21)
cd docs/jmeter/escalera

# Local (docker compose up -d en la raíz del repo)
./run-escalon.sh 1-1 01-500-send-notification.jmx

# Azure: azure.env lo genera ./azure/deploy.sh (BASE_URL del gateway, MP, AZ_RG, GW_APP, NT_APP, LB_MODE, tag de imagen)
ENV_FILE=azure.env ./run-escalon.sh 1-1 01-500-send-notification.jmx
ENV_FILE=azure.env ./run-escalon.sh 1-1 02-2000-send-notification.jmx
ENV_FILE=azure.env ./run-escalon.sh 1-1 03-5000-send-notification.jmx
ENV_FILE=azure.env ./run-escalon.sh 1-1 04-20000-send-notification.jmx
(cd ../../.. && ./azure/scale.sh 2-2)     # repetir; luego 3-6
```

Flujo completo de despliegue y pruebas en la nube: [`../../DESPLIEGUE-AZURE.md`](../../DESPLIEGUE-AZURE.md).

### Evidencia del balanceo

Cada respuesta trae `"instance"`, la réplica que la atendió. `run-escalon.sh` le pasa a JMeter
`-Jsample_variables=instance`, así que el CSV de cada corrida tiene esa columna, y deja un
`<total>/distribucion-instancias.txt`:

```
replica,peticiones,porcentaje
notification-a,250,50.0
notification-b,250,50.0
```

Si atienden menos réplicas que las de la topología, el script lo advierte y la fila de `escalera.csv` lo registra
en `replicas_atendieron`. Ese escalón no representa la topología. Desde la GUI de JMeter, la columna aparece si
agregas `sample_variables=instance` a `user.properties`.

Variables opcionales del script: `ENV_FILE`, `BASE_URL`, `MP` (URL de Mailpit), `EUREKA_URL` (local), `AZ_RG`
(Azure), `MAIL_DOMAIN`, `HEAP`, `RESULTS_DIR` y `NOTA` (texto libre que queda en la fila de `escalera.csv`).

Los `.jmx` se generan con [`generar-planes.py`](generar-planes.py). Si cambias la petición o las aserciones,
edita el generador y regenera (`python docs/jmeter/escalera/generar-planes.py docs/jmeter`) para que los cinco
planes sigan siendo iguales.

## Escenario de falla: una réplica cae a mitad de la carga

Responde a la observación del jurado sobre resiliencia no validada. Se lanza un escalón y se detiene una réplica de
notification-service a mitad de la carga:

```bash
NOTA=falla-replica ENV_FILE=azure.env ./run-escalon.sh 2-2 02-2000-send-notification.jmx &
sleep 30 && az containerapp replica list -g $RG -n notification-spring-cloud --query "[0].name" -o tsv  # elegir una
# detenerla: reiniciar la revisión o bajar a 1 réplica durante la prueba:
az containerapp update -g $RG -n notification-spring-cloud --min-replicas 1 --max-replicas 1
```

**Prueba local de referencia** (13-dic-2026, 1 gateway, 2 réplicas, escalón 2000, réplica `b` detenida a los 25 s):

| Resultado | Valor |
|---|---|
| Respuestas 200 | 1.326 / 2.000 |
| Respuestas 500 | **674 (33,7 %)**: notificaciones perdidas, nadie las reintenta |
| Correos en Mailpit | 1.326 (= respuestas 200, sin duplicados) |
| Duración del escalón | 186 s, inflada por los timeouts de conexión hacia la réplica caída (falta medir la línea base de 2000 sin falla) |

El gateway siguió enviando a la réplica caída hasta que Eureka la expulsó (lease de 90 s por defecto, más el
refresco de 5 s del gateway). En la arquitectura de eventos, el mismo corte no pierde notificaciones, porque
quedan en Kafka y el outbox y se procesan al recuperarse. Esta diferencia es la que hay que reportar.
Las mitigaciones posibles serían un filtro `Retry` en el gateway hacia otra instancia, un lease de Eureka más
corto o un circuit breaker. No están activadas: cambiarían la arquitectura que se está evaluando.

Para las 3 repeticiones por celda que pide el [benchmark comparativo](../../BENCHMARK-COMPARATIVO.md), corre
cada escalón tres veces y anota `NOTA=rep1`, `rep2`, `rep3`. La fecha en el nombre del CSV evita sobrescribir.

## Qué anotar por corrida

`run-escalon.sh` deja una fila por escalón en
[`configuracion-servicios/escalera.csv`](configuracion-servicios/escalera.csv)
(`config,total,threads,loops,seg_jmeter,seg_drenaje,http_ok,codigos,correos,replicas_atendieron,documento,lb_mode,imagen,fecha,nota`), el reporte HTML en
`configuracion-servicios/<config>/<total>/report/index.html` y el `.jtl` crudo al lado. La tabla comparativa
de las tres topologías va en [`configuracion-servicios/README.md`](configuracion-servicios/README.md).

| Métrica | De dónde | Qué dice |
|---|---|---|
| Throughput API (req/s), p95, p99 | Reporte JMeter | Capacidad del camino gateway → notification → SMTP. En la corrida del 2026-12-19 el throughput no cambió con la topología: lo limitó el cliente (ver el análisis en `configuracion-servicios/README.md`); sí bajó el p95 con más réplicas |
| Errores por código | Script (`codigos`) | `503` = correos no enviados (pérdida); `5xx` del gateway = Eureka sin instancias |
| Correos en Mailpit vs `http_ok` | Script | **Deben ser iguales.** Más = el cliente cortó por timeout una petición que sí se envió |
| Segundos de drenaje | Script | Debe ser ~0. Si no lo es, Mailpit va atrasado o hubo timeouts |

Criterio para pasar al siguiente escalón: errores < 1 %, sin timeouts, p95 que no crezca más del doble y
`correos == total`.

**Validez del cliente.** Si el throughput del API sale igual en las tres topologías (como pasó en eventos), el
límite es JMeter y no el sistema. Para comprobarlo, repite el escalón de 20000 en `3-6` con el doble de hilos
(`-Jthreads=80 -Jloops=250`). Si el throughput no sube, el cuello está en el cliente: ver la sección 5 del
[benchmark comparativo](../../BENCHMARK-COMPARATIVO.md).
