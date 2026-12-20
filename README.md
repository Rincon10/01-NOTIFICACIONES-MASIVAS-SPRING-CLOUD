# MPV Proyecto envio notificaciones masivas JAVA
En este trabajo se busca analizar y proponer un sistema capaz de realizar la lectura, procesamiento y manipulación de datos masivos de manera eficiente, centrándonos en el contexto de notificación de facturas clientes, se busca orientar este trabajo a utilizar arquitecturas distribuidas actuales tales como microservicios, buscando así una escalabilidad del sistema al momento de procesar grandes cantidades de datos.

## Arquitectura propuesta 

![alt text](docs/images/02-componentes.drawio.png)

Despliegue actual en Azure Container Apps (más vistas en [`docs/diagramas/`](docs/diagramas/README.md)):

![Contenedores en Azure](docs/diagramas/02-contenedores-azure.png)


### Backend Facade (Gateway)
- Spring Cloud Gateway: el único punto de entrada (`POST /api/notifications`). En Azure es la app
  `gateway-spring-cloud`, la única con ingress externo.
- Enruta cada petición a una réplica de notification-service resuelta con Eureka (`lb://notification-service`).

### Servicio Batch (Spring Batch): movido a su propio proyecto
- El procesamiento por lotes es una de las tres alternativas comparadas en la tesis, por eso ahora
  vive en un proyecto independiente que se despliega por separado:
  `02-NOTIFICACIONES-MASIVAS-SPRING-BATCH`. Lee los destinatarios de PostgreSQL y envía los correos
  directamente por SMTP (Mailpit), con particionado, reintentos y reinicio.
- En este repositorio la carga entra por el gateway (`POST /api/notifications`), por ejemplo desde JMeter.

### Servicio Notificaciones 
- Servicio especializado a recibir peticiones para envío de correos.
- Envía por SMTP (`MAIL_PROVIDER=smtp`, por defecto). En pruebas el servidor SMTP es
  [Mailpit](https://mailpit.axllent.org/), que captura los correos sin entregarlos, igual que en
  DOCUMENT-NOTIFICATION-SYSTEM. La implementación original con Amazon SNS sigue disponible con `MAIL_PROVIDER=sns`.

### Load Balancer (Spring Cloud Gateway)
- Spring Cloud LoadBalancer dentro del gateway: reparte las peticiones entre las réplicas de notification-service
  registradas en Eureka con Round Robin. Cada respuesta trae `instance` (la réplica que la atendió) como evidencia.

### Servicio Discovery (Spring Cloud Netflix)

- Actúa como un servicio de registro de servicios donde cada instancia de un servicio se registra para que otros servicios puedan encontrarla y se puedan comunicar de manera distribuida.


### Servicio configuracion (Spring Cloud Config)

- Servicio que almacena la configuracion de los servicios, funcionando como un middleware entre los microservicios y el repositorio, para obtener la configuracion.
- La configuración del servicio de notificaciones está en [01-NOTIFICACIONES-MASIVAS-SPRING-CLOUD-CONFIG](https://github.com/Rincon10/01-NOTIFICACIONES-MASIVAS-SPRING-CLOUD-CONFIG). Con el perfil `native` se lee desde una carpeta local, sin GitHub.

## Desarrollo 

### Configuraciones y despliegues
A continuación se detalla la configuracion de los proyectos


1. [Configuración y ejecución servicio discovery](01-discovery-service/README.md)
2. [Configuración y ejecución servicio gateway](02-api-gateway-service/README.md)
3. [Configuración y ejecución servicio de configuracion](03-config-service/README.md)
4. [Configuración y ejecución servicio notificacion](04-notification-service/README.md)

### Ejecución rápida con Docker (todo el stack + Mailpit)

```bash
# Clonar este repo y el de configuración lado a lado
git clone https://github.com/Rincon10/01-NOTIFICACIONES-MASIVAS-SPRING-CLOUD.git
git clone https://github.com/Rincon10/01-NOTIFICACIONES-MASIVAS-SPRING-CLOUD-CONFIG.git
cd 01-NOTIFICACIONES-MASIVAS-SPRING-CLOUD
docker compose up --build -d                          # NOTIFICATION_REPLICAS=3 para escalar

curl -X POST http://localhost:8090/api/notifications -H "Content-Type: application/json"   -d '{"email":"cliente1@mailpit.test","subject":"Factura","message":"Su factura esta disponible"}'
# Correo en Mailpit: http://localhost:8025   | Eureka: http://localhost:8761
```

### Documentación adicional
- [Despliegue en Azure Container Apps con Mailpit](docs/DESPLIEGUE-AZURE.md)
  (paso a paso con capturas: [Word](docs/Paso%20a%20paso%20para%20despliegue%20de%20spring%20cloud%20en%20azure.docx);
  evidencia: [docs/evidencias/despliegue-azure-2026-12-19](docs/evidencias/despliegue-azure-2026-12-19/tiempos.txt))
- [Patrones de la arquitectura: Eureka, health checks, balanceo, configuración, circuit breaker](docs/PATRONES.md)
- [Diagramas draw.io (C4, flujo y topologías)](docs/diagramas/README.md)
- [Resultados de la escalera en Azure por topología](docs/jmeter/escalera/configuracion-servicios/README.md)
- [Benchmark comparativo de las tres alternativas](docs/BENCHMARK-COMPARATIVO.md)
- [Resiliencia: Circuit Breaker (Resilience4j) en el gateway, con evidencia](docs/RESILIENCIA.md)
- [Escalera de pruebas JMeter por topología (1-1, 2-2, 3-6)](docs/jmeter/escalera/README.md)

### Despliegue y pruebas en Azure (resumen)

- **Paso a paso en Word** con el comando, la explicación y la captura de cada paso, la prueba de humo y los resultados
  de la escalera: [Paso a paso para despliegue de spring cloud en azure.docx](docs/Paso%20a%20paso%20para%20despliegue%20de%20spring%20cloud%20en%20azure.docx).

- **Apps:** cuatro apps en Azure Container Apps (`discovery-`, `config-`, `notification-` y `gateway-spring-cloud`).
  Las imágenes `*-spring-cloud:1.0` están en `dnsstudentacr`.
- **Environment compartido** con la arquitectura de eventos y la de batch (Central US), con el mismo Mailpit.
  Remitente: `prueba-springcloud@gmail.com`.
- **Escalera JMeter**: 1-1, 2-2 y 3-6 × 500/2000/5000/20000. 12 corridas válidas con 0 errores y 100 % de los correos
  entregados. El tiempo hasta el último correo fue ~1,7 veces menor que el de eventos.
  [Resultados](docs/jmeter/escalera/configuracion-servicios/README.md).
- **Estado:** las apps están apagadas (`min-replicas 0`). Para encenderlas, ver
  [DESPLIEGUE-AZURE.md](docs/DESPLIEGUE-AZURE.md#estado-actual-y-cómo-volver-a-encender).

### Video Funcionamiento Arquitectura propuesta

Video de funcionamiento de la arquitectura propuesta [aqui](https://www.youtube.com/watch?v=XnXMrjMVN4Q)
