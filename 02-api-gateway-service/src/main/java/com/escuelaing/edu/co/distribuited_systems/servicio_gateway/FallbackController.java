package com.escuelaing.edu.co.distribuited_systems.servicio_gateway;

import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import java.util.Map;

/**
 * Respuesta del gateway cuando el Circuit Breaker esta abierto o la llamada a notification-service fallo.
 * Solo se usa con el perfil {@code circuitbreaker} (ver application-circuitbreaker.yml).
 * <p>
 * Importante para la tesis: el fallback NO envia la notificacion ni la guarda. Solo responde rapido y evita
 * seguir cargando un servicio que esta fallando. La notificacion se pierde, salvo que el cliente reintente.
 */
@RestController
public class FallbackController {

    @RequestMapping("/fallback/notifications")
    public ResponseEntity<Map<String, String>> notificationsFallback() {
        return ResponseEntity.status(HttpStatus.SERVICE_UNAVAILABLE).body(Map.of(
                "httpStatusCode", "SERVICE_UNAVAILABLE",
                "message", "Circuit breaker: notification-service no disponible. La notificacion NO se envio; reintente mas tarde.",
                "source", "api-gateway-fallback"));
    }
}
