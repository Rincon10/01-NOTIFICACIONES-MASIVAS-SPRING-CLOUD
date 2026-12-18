package com.escuelaing.edu.co.distribuited_systems.notification_service;

import com.escuelaing.edu.co.distribuited_systems.notification_service.dto.NotificationRequest;
import com.icegreen.greenmail.configuration.GreenMailConfiguration;
import com.icegreen.greenmail.junit5.GreenMailExtension;
import com.icegreen.greenmail.util.ServerSetup;
import jakarta.mail.BodyPart;
import jakarta.mail.Part;
import jakarta.mail.internet.MimeMessage;
import jakarta.mail.internet.MimeMultipart;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.RegisterExtension;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.test.web.client.TestRestTemplate;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.test.context.DynamicPropertyRegistry;
import org.springframework.test.context.DynamicPropertySource;

import java.io.IOException;
import java.net.ServerSocket;
import java.nio.charset.StandardCharsets;

import static org.assertj.core.api.Assertions.assertThat;

/**
 * Prueba de punta a punta del envio SMTP con un servidor de correo en memoria (GreenMail),
 * equivalente a Mailpit pero sin Docker: corre en cualquier entorno (local, CI, Claude Code).
 */
@SpringBootTest(webEnvironment = SpringBootTest.WebEnvironment.RANDOM_PORT, properties = {
        "spring.cloud.config.enabled=false",
        "eureka.client.enabled=false",
        "notification.mail.provider=smtp",
        "notification.mail.from=no-reply@test.local"
})
class NotificationServiceApplicationTests {

    private static final int SMTP_PORT = freePort();

    // Se reinicia en cada prueba (buzon vacio); el puerto es fijo para que Spring lo conozca al arrancar.
    @RegisterExtension
    static GreenMailExtension greenMail = new GreenMailExtension(new ServerSetup(SMTP_PORT, "127.0.0.1", ServerSetup.PROTOCOL_SMTP))
            .withConfiguration(GreenMailConfiguration.aConfig().withDisabledAuthentication());

    private static int freePort() {
        try (ServerSocket socket = new ServerSocket(0)) {
            return socket.getLocalPort();
        } catch (IOException e) {
            throw new IllegalStateException(e);
        }
    }

    @DynamicPropertySource
    static void mailProperties(DynamicPropertyRegistry registry) {
        registry.add("spring.mail.host", () -> "127.0.0.1");
        registry.add("spring.mail.port", () -> SMTP_PORT);
    }

    @Autowired
    private TestRestTemplate restTemplate;

    @Test
    void sendsEmailThroughSmtp() throws Exception {
        NotificationRequest request = new NotificationRequest("cliente@test.local", "Su factura esta lista", "Factura");

        ResponseEntity<String> response = restTemplate.postForEntity("/api/notifications", request, String.class);

        assertThat(response.getStatusCode()).isEqualTo(HttpStatus.OK);
        assertThat(response.getBody()).contains("\"instance\":\"");
        MimeMessage[] received = greenMail.getReceivedMessages();
        assertThat(received).hasSize(1);
        assertThat(received[0].getSubject()).isEqualTo("Factura");
        assertThat(received[0].getAllRecipients()[0].toString()).isEqualTo("cliente@test.local");
    }

    @Test
    void usesDefaultSubjectWhenMissing() throws Exception {
        NotificationRequest request = new NotificationRequest("cliente@test.local", "Mensaje", null);

        restTemplate.postForEntity("/api/notifications", request, String.class);

        assertThat(greenMail.getReceivedMessages()[0].getSubject()).isEqualTo("Notificacion");
    }

    @Test
    void rejectsRequestWithoutEmail() {
        NotificationRequest request = new NotificationRequest(null, "Mensaje", "Asunto");

        ResponseEntity<String> response = restTemplate.postForEntity("/api/notifications", request, String.class);

        assertThat(response.getStatusCode()).isEqualTo(HttpStatus.BAD_REQUEST);
        assertThat(greenMail.getReceivedMessages()).isEmpty();
    }

    @Test
    void attachesGeneratedPdf() throws Exception {
        NotificationRequest request = new NotificationRequest("cliente@test.local", "Adjunto su factura", "Factura", "PDF");

        ResponseEntity<String> response = restTemplate.postForEntity("/api/notifications", request, String.class);

        assertThat(response.getStatusCode()).isEqualTo(HttpStatus.OK);
        assertThat(response.getBody()).containsPattern("\"documentId\":\"[0-9a-f-]{36}\"");
        BodyPart attachment = attachmentOf(greenMail.getReceivedMessages()[0]);
        assertThat(attachment.getFileName()).matches("document-[0-9a-f-]{36}\\.pdf");
        assertThat(attachment.getContentType()).startsWith("application/pdf");
        byte[] bytes = attachment.getInputStream().readAllBytes();
        String pdf = new String(bytes, StandardCharsets.ISO_8859_1);
        // Los offsets de la tabla xref deben apuntar exactamente a cada objeto: prueba que los bytes llegaron intactos.
        int xref = Integer.parseInt(pdf.substring(pdf.indexOf("startxref\n") + 10, pdf.indexOf("\n%%EOF")));
        assertThat(pdf.substring(xref)).startsWith("xref\n");
        assertThat(pdf).doesNotContain("\r");
        assertThat(pdf).startsWith("%PDF-1.4").contains("Customer ID: cliente@test.local").endsWith("%%EOF\n");
    }

    @Test
    void attachesGeneratedHtml() throws Exception {
        NotificationRequest request = new NotificationRequest("cliente@test.local", "Adjunto", "Factura", "html");

        restTemplate.postForEntity("/api/notifications", request, String.class);

        BodyPart attachment = attachmentOf(greenMail.getReceivedMessages()[0]);
        assertThat(attachment.getFileName()).endsWith(".html");
        assertThat(new String(attachment.getInputStream().readAllBytes(), StandardCharsets.UTF_8))
                .contains("<h1>Document Generated</h1>");
    }

    @Test
    void noneMeansNoAttachment() throws Exception {
        NotificationRequest request = new NotificationRequest("cliente@test.local", "Mensaje", "Asunto", "NONE");

        ResponseEntity<String> response = restTemplate.postForEntity("/api/notifications", request, String.class);

        assertThat(response.getStatusCode()).isEqualTo(HttpStatus.OK);
        assertThat(response.getBody()).contains("\"documentId\":null");
        assertThat(greenMail.getReceivedMessages()[0].getContent()).isInstanceOf(String.class);
    }

    @Test
    void rejectsUnsupportedDocumentType() {
        NotificationRequest request = new NotificationRequest("cliente@test.local", "Mensaje", "Asunto", "XLSX");

        ResponseEntity<String> response = restTemplate.postForEntity("/api/notifications", request, String.class);

        assertThat(response.getStatusCode()).isEqualTo(HttpStatus.BAD_REQUEST);
        assertThat(greenMail.getReceivedMessages()).isEmpty();
    }

    private static BodyPart attachmentOf(MimeMessage message) throws Exception {
        MimeMultipart multipart = (MimeMultipart) message.getContent();
        for (int i = 0; i < multipart.getCount(); i++) {
            BodyPart part = multipart.getBodyPart(i);
            if (Part.ATTACHMENT.equalsIgnoreCase(part.getDisposition())) {
                return part;
            }
        }
        throw new AssertionError("El correo no trae adjunto");
    }
}
