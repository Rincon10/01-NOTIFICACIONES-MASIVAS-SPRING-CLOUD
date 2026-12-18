# Notification service

Recibe `POST /api/notifications` (`{"email","subject","message","documentType"}`) y envía el correo de forma
**síncrona**: responde `200` cuando el servidor SMTP aceptó el mensaje, o `503` si falló.

## Documento adjunto

Si la petición trae `documentType` (`PDF` o `HTML`), el servicio genera el documento en línea y lo adjunta al
correo (`document-<id>.pdf`). La lógica es la misma de `ContentGeneratorImpl` en DOCUMENT-NOTIFICATION-SYSTEM, para
que el benchmark compare el mismo trabajo. Sin `documentType`, o con `NONE`, el correo va sin adjunto. Un tipo no
soportado responde `400`, y con `MAIL_PROVIDER=sns` responde `501`, porque SNS no admite adjuntos.

El adjunto se envía con `Content-Transfer-Encoding: base64` forzado. El PDF es ASCII puro, y si viajara como texto
el SMTP convertiría los saltos de línea a CRLF y descuadraría la tabla `xref`: el PDF llegaría corrupto. La
prueba `attachesGeneratedPdf` lo verifica.

## Proveedor de correo

| Variable | Default | Descripción |
|---|---|---|
| `MAIL_PROVIDER` | `smtp` | `smtp` (Mailpit, Gmail o cualquier SMTP) o `sns` (Amazon SNS, implementación original) |
| `MAIL_HOST` / `MAIL_PORT` | `localhost` / `1025` | Servidor SMTP. Mailpit escucha en 1025 sin autenticación |
| `MAIL_SMTP_AUTH` / `MAIL_SMTP_STARTTLS_ENABLE` | `false` / `false` | En `true` para Gmail (`smtp.gmail.com:587`) |
| `MAIL_USERNAME` / `MAIL_PASSWORD` | vacío | Credenciales SMTP (solo si hay autenticación) |
| `MAIL_FROM` | `no-reply@notificaciones.local` | Remitente |
| `MAIL_DEFAULT_SUBJECT` | `Notificacion` | Asunto cuando la petición no trae uno |

Ejecución local con Mailpit:

```bash
docker run -d -p 8025:8025 -p 1025:1025 axllent/mailpit:v1.21
mvn spring-boot:run -Dspring-boot.run.arguments="--eureka.client.enabled=false --server.port=8080"
curl -X POST localhost:8080/api/notifications -H "Content-Type: application/json"   -d '{"email":"a@mailpit.test","subject":"Hola","message":"Prueba"}'
# http://localhost:8025
```

Métricas para el benchmark (actuator): `notifications.sent`, `notifications.failed` y
`notifications.smtp.send` y `notifications.document.generate` (percentiles) en `/actuator/metrics` y `/actuator/prometheus`.

Pruebas: `mvn test` levanta un SMTP en memoria (GreenMail), así que no necesita Docker ni Mailpit.

## Implementación original con Amazon SNS (`MAIL_PROVIDER=sns`)


lo primero que haremos sera crear el topic en SNS de aws 
![alt text](../docs/images/04-notification-service/02-creacion-topic.png)



en nuestro caso lo llamamos Customer Notifications
![alt text](../docs/images/04-notification-service/01-creacion-topic.png)


para la integracion con nuestra aplicacion java, usaremos informacion que nos proporciona AWS

![alt text](../docs/images/04-notification-service/03-creacion-topic.png)


Ponemos a ejecutar nuestro servicio

![alt text](../docs/images/04-notification-service/05-ejecucion.png)

y hacemos una peticion para validar su funcionamiento

![alt text](../docs/images/04-notification-service/04-peticion-local.png)

ahora subiremos mas instancias del servicio, para validar su capacidad de escalabilidad
![alt text](../docs/images/04-notification-service/06-ejecucion-multiple-2.png)


validamos en el discovery cuantas instancias tiene
![alt text](../docs/images/04-notification-service/06-ejecucion-multiple-1.png)


