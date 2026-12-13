package com.escuelaing.edu.co.distribuited_systems.notification_service.service;

import com.escuelaing.edu.co.distribuited_systems.notification_service.config.data.MailConfigData;
import com.escuelaing.edu.co.distribuited_systems.notification_service.document.DocumentGenerator;
import com.escuelaing.edu.co.distribuited_systems.notification_service.document.DocumentType;
import com.escuelaing.edu.co.distribuited_systems.notification_service.document.GeneratedDocument;
import com.escuelaing.edu.co.distribuited_systems.notification_service.dto.NotificationRequest;
import com.escuelaing.edu.co.distribuited_systems.notification_service.dto.NotificationResponse;
import io.micrometer.core.instrument.Counter;
import io.micrometer.core.instrument.MeterRegistry;
import io.micrometer.core.instrument.Timer;
import jakarta.mail.MessagingException;
import jakarta.mail.Part;
import jakarta.mail.internet.MimeBodyPart;
import jakarta.mail.internet.MimeMessage;
import jakarta.activation.DataHandler;
import jakarta.mail.util.ByteArrayDataSource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.http.HttpStatus;
import org.springframework.mail.MailException;
import org.springframework.mail.javamail.JavaMailSender;
import org.springframework.mail.javamail.MimeMessageHelper;
import org.springframework.stereotype.Service;
import org.springframework.util.StringUtils;

import java.util.Optional;
import java.util.UUID;

/**
 * Envio de notificaciones por SMTP (Mailpit en pruebas, Gmail u otro servidor en uso real).
 * <p>
 * El envio es sincrono: la respuesta HTTP se devuelve cuando el servidor SMTP acepto el
 * mensaje. Esto es justamente lo que caracteriza a la alternativa de microservicios sincronos
 * frente a la arquitectura basada en eventos, donde la peticion HTTP se acepta antes de enviar.
 * <p>
 * Si la peticion trae {@code documentType}, el documento se genera en linea y va adjunto al correo,
 * igual que en DOCUMENT-NOTIFICATION-SYSTEM (alla lo genera generator-service y viaja por Kafka).
 *
 * @author Ivan Camilo Rincon Saavedra
 * @version 2.0
 */
@Slf4j
@Service
@ConditionalOnProperty(name = "notification.mail.provider", havingValue = "smtp", matchIfMissing = true)
public class NotificationServiceSmtpImpl implements NotificationService {

    private final JavaMailSender mailSender;
    private final MailConfigData mailConfigData;
    private final DocumentGenerator documentGenerator;
    private final Counter sentCounter;
    private final Counter failedCounter;
    private final Timer sendTimer;
    private final Timer generateTimer;

    public NotificationServiceSmtpImpl(JavaMailSender mailSender, MailConfigData mailConfigData,
                                       DocumentGenerator documentGenerator, MeterRegistry meterRegistry) {
        this.mailSender = mailSender;
        this.mailConfigData = mailConfigData;
        this.documentGenerator = documentGenerator;
        this.sentCounter = Counter.builder("notifications.sent").tag("provider", "smtp").register(meterRegistry);
        this.failedCounter = Counter.builder("notifications.failed").tag("provider", "smtp").register(meterRegistry);
        this.sendTimer = Timer.builder("notifications.smtp.send").publishPercentiles(0.5, 0.95, 0.99)
                .register(meterRegistry);
        this.generateTimer = Timer.builder("notifications.document.generate").publishPercentiles(0.5, 0.95, 0.99)
                .register(meterRegistry);
    }

    @Override
    public NotificationResponse sendNotification(NotificationRequest request) {
        if (!StringUtils.hasText(request.getEmail())) {
            return NotificationResponse.builder()
                    .httpStatusCode(HttpStatus.BAD_REQUEST)
                    .message("El campo email es obligatorio")
                    .build();
        }

        Optional<DocumentType> documentType = Optional.empty();
        // "NONE" equivale a omitir el campo: permite a JMeter medir el mismo plan con y sin documento.
        if (StringUtils.hasText(request.getDocumentType()) && !"NONE".equalsIgnoreCase(request.getDocumentType().trim())) {
            documentType = DocumentType.parse(request.getDocumentType());
            if (documentType.isEmpty()) {
                return NotificationResponse.builder()
                        .httpStatusCode(HttpStatus.BAD_REQUEST)
                        .message("Unsupported document type: " + request.getDocumentType() + " (use PDF or HTML)")
                        .build();
            }
        }

        try {
            GeneratedDocument document = documentType
                    .map(type -> generateTimer.record(() ->
                            documentGenerator.generate(type, request.getEmail(), UUID.randomUUID().toString())))
                    .orElse(null);
            MimeMessage message = buildMessage(request, document);
            sendTimer.record(() -> mailSender.send(message));
            sentCounter.increment();
            return NotificationResponse.builder()
                    .httpStatusCode(HttpStatus.OK)
                    .message("Notification sent with message ID: " + message.getMessageID())
                    .documentId(document == null ? null : document.documentId())
                    .build();
        } catch (MessagingException | MailException exception) {
            failedCounter.increment();
            log.error("Error enviando el correo a {}: {}", request.getEmail(), exception.getMessage());
            return NotificationResponse.builder()
                    .httpStatusCode(HttpStatus.SERVICE_UNAVAILABLE)
                    .message("Error sending the email: " + exception.getMessage())
                    .build();
        }
    }

    private MimeMessage buildMessage(NotificationRequest request, GeneratedDocument document)
            throws MessagingException {
        MimeMessage mimeMessage = mailSender.createMimeMessage();
        MimeMessageHelper helper = new MimeMessageHelper(mimeMessage, document != null, "UTF-8");
        helper.setFrom(mailConfigData.getFrom());
        helper.setTo(request.getEmail());
        helper.setSubject(StringUtils.hasText(request.getSubject())
                ? request.getSubject() : mailConfigData.getDefaultSubject());
        helper.setText(request.getMessage() == null ? "" : request.getMessage(), false);
        if (document != null) {
            helper.getRootMimeMultipart().addBodyPart(attachment(document));
        }
        // Se fija el Message-ID antes de enviar para poder devolverlo y rastrearlo en Mailpit.
        mimeMessage.saveChanges();
        return mimeMessage;
    }

    /**
     * Adjunto con Content-Transfer-Encoding base64 forzado. El PDF generado es ASCII puro y, si JavaMail lo
     * enviara como texto (7bit/quoted-printable), el transporte SMTP convertiria los saltos de linea a CRLF y
     * desplazaria los offsets de la tabla xref: el PDF llegaria corrupto.
     */
    private MimeBodyPart attachment(GeneratedDocument document) throws MessagingException {
        MimeBodyPart part = new MimeBodyPart();
        part.setDataHandler(new DataHandler(new ByteArrayDataSource(document.content(), document.mimeType())));
        part.setFileName(document.fileName());
        part.setDisposition(Part.ATTACHMENT);
        part.setHeader("Content-Transfer-Encoding", "base64");
        return part;
    }
}
