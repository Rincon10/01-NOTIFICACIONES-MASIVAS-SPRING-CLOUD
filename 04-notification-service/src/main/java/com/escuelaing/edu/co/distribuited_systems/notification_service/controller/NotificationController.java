package com.escuelaing.edu.co.distribuited_systems.notification_service.controller;

import com.escuelaing.edu.co.distribuited_systems.notification_service.dto.NotificationRequest;
import com.escuelaing.edu.co.distribuited_systems.notification_service.dto.NotificationResponse;
import com.escuelaing.edu.co.distribuited_systems.notification_service.service.NotificationService;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

/**
 * @author Ivan Camilo Rincon Saavedra
 * @version 1.0
 * @since 12/5/2024
 */
@RestController
@RequestMapping("/api/notifications")
public class NotificationController {
    private final NotificationService notificationService;
    private final String instanceId;

    /**
     * @param instanceId en Azure Container Apps es el nombre de la replica (CONTAINER_APP_REPLICA_NAME);
     *                   en Docker, el hostname del contenedor.
     */
    public NotificationController(NotificationService notificationService,
                                  @Value("${CONTAINER_APP_REPLICA_NAME:${HOSTNAME:${COMPUTERNAME:local}}}") String instanceId) {
        this.notificationService = notificationService;
        this.instanceId = instanceId;
    }

    @PostMapping
    public ResponseEntity<NotificationResponse> sendNotification(@RequestBody NotificationRequest request) {

        var response = notificationService.sendNotification(request);
        response.setInstance(instanceId);
        return ResponseEntity.status(response.getHttpStatusCode().value())
                .body(response);
    }
}
