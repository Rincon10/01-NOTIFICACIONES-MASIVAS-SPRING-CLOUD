package com.escuelaing.edu.co.distribuited_systems.notification_service.dto;

import lombok.AllArgsConstructor;
import lombok.Builder;
import lombok.Data;
import lombok.NoArgsConstructor;

/**
 * @author Ivan Camilo Rincon Saavedra
 * @version 1.0
 * @since 12/5/2024
 */
@Data
@AllArgsConstructor
@NoArgsConstructor
@Builder
public class NotificationRequest {
    private String email;
    private String message;
    private String subject;
    /**
     * Documento a generar y adjuntar: PDF o HTML, como en DOCUMENT-NOTIFICATION-SYSTEM.
     * Si se omite, el correo se envia sin adjunto.
     */
    private String documentType;

    public NotificationRequest(String email, String message, String subject) {
        this(email, message, subject, null);
    }
}
