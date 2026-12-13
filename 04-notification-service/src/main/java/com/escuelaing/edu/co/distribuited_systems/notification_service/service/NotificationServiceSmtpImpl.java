package com.escuelaing.edu.co.distribuited_systems.notification_service.service;

import com.escuelaing.edu.co.distribuited_systems.notification_service.config.data.MailConfigData;
import com.escuelaing.edu.co.distribuited_systems.notification_service.dto.NotificationRequest;
import com.escuelaing.edu.co.distribuited_systems.notification_service.dto.NotificationResponse;
import io.micrometer.core.instrument.Counter;
import io.micrometer.core.instrument.MeterRegistry;
import io.micrometer.core.instrument.Timer;
import jakarta.mail.MessagingException;
import jakarta.mail.internet.MimeMessage;
import lombok.extern.slf4j.Slf4j;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.http.HttpStatus;
import org.springframework.mail.MailException;
import org.springframework.mail.javamail.JavaMailSender;
import org.springframework.mail.javamail.MimeMessageHelper;
import org.springframework.stereotype.Service;
import org.springframework.util.StringUtils;

/**
 * Envio de notificaciones por SMTP (Mailpit en pruebas, Gmail u otro servidor en uso real).
 * <p>
 * El envio es sincrono: la respuesta HTTP se devuelve cuando el servidor SMTP acepto el
 * mensaje. Esto es justamente lo que caracteriza a la alternativa de microservicios sincronos
 * frente a la arquitectura basada en eventos, donde la peticion HTTP se acepta antes de enviar.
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
    private final Counter sentCounter;
    private final Counter failedCounter;
    private final Timer sendTimer;

    public NotificationServiceSmtpImpl(JavaMailSender mailSender, MailConfigData mailConfigData,
                                       MeterRegistry meterRegistry) {
        this.mailSender = mailSender;
        this.mailConfigData = mailConfigData;
        this.sentCounter = Counter.builder("notifications.sent").tag("provider", "smtp").register(meterRegistry);
        this.failedCounter = Counter.builder("notifications.failed").tag("provider", "smtp").register(meterRegistry);
        this.sendTimer = Timer.builder("notifications.smtp.send").publishPercentiles(0.5, 0.95, 0.99)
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

        try {
            MimeMessage message = buildMessage(request);
            sendTimer.record(() -> mailSender.send(message));
            sentCounter.increment();
            return NotificationResponse.builder()
                    .httpStatusCode(HttpStatus.OK)
                    .message("Notification sent with message ID: " + message.getMessageID())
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

    private MimeMessage buildMessage(NotificationRequest request) throws MessagingException {
        MimeMessage mimeMessage = mailSender.createMimeMessage();
        MimeMessageHelper helper = new MimeMessageHelper(mimeMessage, "UTF-8");
        helper.setFrom(mailConfigData.getFrom());
        helper.setTo(request.getEmail());
        helper.setSubject(StringUtils.hasText(request.getSubject())
                ? request.getSubject() : mailConfigData.getDefaultSubject());
        helper.setText(request.getMessage() == null ? "" : request.getMessage(), false);
        // Se fija el Message-ID antes de enviar para poder devolverlo y rastrearlo en Mailpit.
        mimeMessage.saveChanges();
        return mimeMessage;
    }
}
