package com.escuelaing.edu.co.distribuited_systems.notification_service.config.data;

import lombok.Data;
import org.springframework.boot.context.properties.ConfigurationProperties;
import org.springframework.stereotype.Component;

/**
 * Propiedades del envio de correo ({@code notification.mail.*}).
 * <p>
 * {@code provider} selecciona el adaptador de salida:
 * <ul>
 *   <li>{@code smtp} (por defecto): cualquier servidor SMTP. En pruebas se apunta a Mailpit,
 *       que captura los correos sin entregarlos.</li>
 *   <li>{@code sns}: Amazon SNS, implementacion original del MVP.</li>
 * </ul>
 *
 * @author Ivan Camilo Rincon Saavedra
 * @version 2.0
 */
@Component
@ConfigurationProperties(prefix = "notification.mail")
@Data
public class MailConfigData {

    private String provider = "smtp";
    private String from = "no-reply@notificaciones.local";
    /** Asunto usado cuando la peticion no trae uno. */
    private String defaultSubject = "Notificacion";
}
