package com.escuelaing.edu.co.distribuited_systems.servicio_gateway;

import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.reactive.AutoConfigureWebTestClient;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.http.MediaType;
import org.springframework.test.context.ActiveProfiles;
import org.springframework.test.context.DynamicPropertyRegistry;
import org.springframework.test.context.DynamicPropertySource;
import org.springframework.test.web.reactive.server.WebTestClient;

import java.io.IOException;
import java.net.ServerSocket;

/**
 * Perfil "circuitbreaker": con notification-service inalcanzable, el gateway responde con su fallback y, tras
 * {@code minimum-number-of-calls} fallas, abre el circuito y deja de llamar al servicio.
 */
@SpringBootTest(webEnvironment = SpringBootTest.WebEnvironment.RANDOM_PORT, properties = {
        "eureka.client.enabled=false",
        "resilience4j.timelimiter.instances.notificationCB.timeout-duration=2s"
})
@AutoConfigureWebTestClient
@ActiveProfiles("circuitbreaker")
class CircuitBreakerProfileTests {

    @DynamicPropertySource
    static void properties(DynamicPropertyRegistry registry) {
        // Un puerto libre en el que no escucha nadie: cada llamada a notification-service falla.
        registry.add("NOTIFICATION_URI", () -> "http://127.0.0.1:" + freePort());
    }

    @Autowired
    private WebTestClient client;

    @Test
    void opensTheCircuitAndAnswersWithTheFallback() {
        for (int i = 0; i < 5; i++) {
            client.post().uri("/api/notifications")
                    .contentType(MediaType.APPLICATION_JSON)
                    .bodyValue("{\"email\":\"a@mailpit.test\",\"message\":\"m\"}")
                    .exchange()
                    .expectStatus().isEqualTo(503)
                    .expectBody().jsonPath("$.source").isEqualTo("api-gateway-fallback");
        }

        client.get().uri("/actuator/circuitbreakers").exchange()
                .expectStatus().isOk()
                .expectBody().jsonPath("$.circuitBreakers.notificationCB.state").isEqualTo("OPEN");

        // Con el circuito abierto la llamada ni se intenta: sube notPermittedCalls.
        client.post().uri("/api/notifications")
                .contentType(MediaType.APPLICATION_JSON)
                .bodyValue("{\"email\":\"a@mailpit.test\",\"message\":\"m\"}")
                .exchange()
                .expectStatus().isEqualTo(503);
        client.get().uri("/actuator/circuitbreakers").exchange()
                .expectBody().jsonPath("$.circuitBreakers.notificationCB.notPermittedCalls").isEqualTo(1);
    }

    private static int freePort() {
        try (ServerSocket socket = new ServerSocket(0)) {
            return socket.getLocalPort();
        } catch (IOException e) {
            throw new IllegalStateException(e);
        }
    }
}
