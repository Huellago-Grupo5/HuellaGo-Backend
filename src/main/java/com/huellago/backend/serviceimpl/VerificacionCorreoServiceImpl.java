package com.huellago.backend.serviceimpl;

import java.security.SecureRandom;
import java.util.Locale;

import org.springframework.core.env.Environment;
import org.springframework.http.HttpStatus;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.mail.SimpleMailMessage;
import org.springframework.mail.javamail.JavaMailSender;
import org.springframework.mail.javamail.JavaMailSenderImpl;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.server.ResponseStatusException;
import org.springframework.security.crypto.bcrypt.BCryptPasswordEncoder;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;

import com.huellago.backend.services.VerificacionCorreoService;

@Service
public class VerificacionCorreoServiceImpl implements VerificacionCorreoService {
    private static final Logger LOGGER = LoggerFactory.getLogger(VerificacionCorreoServiceImpl.class);
    private static final int MAX_INTENTOS = 5;
    private static final int MAX_REENVIO_DIARIO = 5;
    private final JdbcTemplate jdbc;
    private final ObjectProvider<JavaMailSender> mail;
    private final Environment env;
    private final SecureRandom random = new SecureRandom();
    private final BCryptPasswordEncoder encoder = new BCryptPasswordEncoder();

    public VerificacionCorreoServiceImpl(JdbcTemplate jdbc, ObjectProvider<JavaMailSender> mail, Environment env) {
        this.jdbc = jdbc; this.mail = mail; this.env = env;
    }

    @Override
    @Transactional
    public void enviar(Long usuarioId, String correo, String proposito) {
        String email = correo.trim().toLowerCase(Locale.ROOT);
        JavaMailSender sender = verificarConfiguracionSmtp();
        Integer recientes = jdbc.queryForObject("SELECT count(*) FROM codigos_verificacion_correo "
                + "WHERE usuario_id=? AND proposito=? AND enviado_en > now() - interval '1 minute'", Integer.class,
                usuarioId, proposito);
        Integer diarios = jdbc.queryForObject("SELECT count(*) FROM codigos_verificacion_correo "
                + "WHERE usuario_id=? AND proposito=? AND enviado_en > now() - interval '24 hours'", Integer.class,
                usuarioId, proposito);
        if (recientes != null && recientes > 0 || diarios != null && diarios >= MAX_REENVIO_DIARIO) {
            throw new ResponseStatusException(HttpStatus.TOO_MANY_REQUESTS,
                    "Espera antes de solicitar otro código");
        }
        jdbc.update("UPDATE codigos_verificacion_correo SET usado_en=now() WHERE usuario_id=? "
                + "AND proposito=? AND usado_en IS NULL", usuarioId, proposito);
        String codigo = "%06d".formatted(random.nextInt(1_000_000));
        jdbc.update("INSERT INTO codigos_verificacion_correo(usuario_id,correo,proposito,codigo_hash,vence_en) "
                + "VALUES (?,?,?,?,now() + interval '10 minutes')", usuarioId, email, proposito, encoder.encode(codigo));
        SimpleMailMessage message = new SimpleMailMessage();
        message.setFrom(env.getRequiredProperty("huellago.verification.from"));
        message.setTo(email);
        message.setSubject("Código de verificación de HuellaGo");
        message.setText("Tu código de verificación es " + codigo + ". Vence en 10 minutos. "
                + "Si no solicitaste este código, puedes ignorar este mensaje.");
        try { sender.send(message); }
        catch (RuntimeException exception) {
            // No registrar el destinatario, el mensaje, las credenciales ni el código.
            LOGGER.warn("Falló el envío SMTP de un código de verificación (tipo={})",
                    exception.getClass().getSimpleName());
            throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE,
                    "No se pudo enviar el código. Revisa la configuración SMTP e inténtalo más tarde");
        }
    }

    private JavaMailSender verificarConfiguracionSmtp() {
        if (!env.getProperty("huellago.verification.enabled", Boolean.class, false)) {
            LOGGER.warn("Envío de verificación no disponible: la verificación por correo está deshabilitada");
            throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE,
                    "La verificación por correo no está configurada");
        }
        JavaMailSender sender = mail.getIfAvailable();
        String remitente = env.getProperty("huellago.verification.from", "").trim();
        if (sender == null || !remitente.matches("[^\\s@<>]+@[^\\s@<>]+\\.[^\\s@<>]+")) {
            LOGGER.warn("Envío de verificación no disponible: falta activación, remitente o servicio SMTP");
            throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE,
                    "La verificación por correo no está configurada");
        }
        if (sender instanceof JavaMailSenderImpl smtp) {
            String host = smtp.getHost();
            boolean local = "localhost".equalsIgnoreCase(host) || "127.0.0.1".equals(host);
            var properties = smtp.getJavaMailProperties();
            boolean ssl = Boolean.parseBoolean(properties.getProperty("mail.smtp.ssl.enable", "false"));
            boolean startTls = Boolean.parseBoolean(properties.getProperty("mail.smtp.starttls.enable", "false"));
            boolean startTlsRequired = Boolean.parseBoolean(properties.getProperty("mail.smtp.starttls.required", "false"));
            boolean auth = Boolean.parseBoolean(properties.getProperty("mail.smtp.auth", "true"));
            if (host == null || host.isBlank() || smtp.getPort() < 1 || smtp.getPort() > 65535
                    || !local && !ssl && !(startTls && startTlsRequired)
                    || !local && auth && (smtp.getUsername() == null || smtp.getUsername().isBlank()
                    || smtp.getPassword() == null || smtp.getPassword().isBlank())) {
                LOGGER.warn("Envío de verificación no disponible: configuración SMTP incompleta o insegura");
                throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE,
                        "La verificación por correo no está configurada correctamente");
            }
            properties.putIfAbsent("mail.smtp.connectiontimeout", "5000");
            properties.putIfAbsent("mail.smtp.timeout", "5000");
            properties.putIfAbsent("mail.smtp.writetimeout", "5000");
            properties.setProperty("mail.debug", "false");
            properties.setProperty("mail.smtp.ssl.checkserveridentity", "true");
            smtp.getSession().setDebug(false);
        }
        return sender;
    }

    @Override
    @Transactional(propagation = org.springframework.transaction.annotation.Propagation.REQUIRES_NEW,
            noRollbackFor = ResponseStatusException.class)
    public void validar(Long usuarioId, String correo, String proposito, String codigo) {
        var records = jdbc.query("SELECT id,codigo_hash,intentos,vence_en > now() vigente FROM "
                        + "codigos_verificacion_correo WHERE usuario_id=? AND correo=? AND proposito=? "
                        + "AND usado_en IS NULL ORDER BY creado_en DESC LIMIT 1 FOR UPDATE",
                (rs, row) -> new PendingCode(rs.getLong("id"), rs.getString("codigo_hash"),
                        rs.getInt("intentos"), rs.getBoolean("vigente")),
                usuarioId, correo.trim().toLowerCase(Locale.ROOT), proposito);
        if (records.isEmpty()) throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                "No hay un código pendiente para ese correo");
        PendingCode row = records.get(0);
        long id = row.id();
        int attempts = row.attempts();
        if (attempts >= MAX_INTENTOS) throw new ResponseStatusException(HttpStatus.TOO_MANY_REQUESTS,
                "Se agotaron los intentos; solicita un código nuevo");
        if (!row.valid()) throw new ResponseStatusException(HttpStatus.GONE,
                "El código venció; solicita uno nuevo");
        if (!encoder.matches(codigo, row.hash())) {
            jdbc.update("UPDATE codigos_verificacion_correo SET intentos=intentos+1 WHERE id=?", id);
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST, "El código no es válido");
        }
        jdbc.update("UPDATE codigos_verificacion_correo SET usado_en=now() WHERE id=?", id);
    }

    private record PendingCode(long id, String hash, int attempts, boolean valid) {}
}
