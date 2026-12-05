package com.huellago.backend.serviceimpl;

import com.huellago.backend.security.*;
import com.huellago.backend.services.LimiteRecuperacionService;
import org.springframework.beans.factory.annotation.Qualifier;
import org.springframework.core.env.Environment;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Service;
import java.time.*;
import java.util.*;

/** Ventana móvil exacta y reserva conjunta correo/IP, atómica por instancia y sin E/S bajo el monitor. */
@Service
public class LimiteRecuperacionServiceImpl implements LimiteRecuperacionService {
    private final Clock reloj;
    private final OrigenRecuperacion origen;
    private final Duration ventana;
    private final Duration intervalo;
    private final int maxCorreo;
    private final int maxIp;
    private final int capacidad;
    private final Map<String, Deque<Instant>> intentos = new HashMap<>();
    private final Map<String, Deque<Instant>> intentosRestablecimiento = new HashMap<>();
    private final int maxIntentosRestablecimiento;
    private final Duration ventanaRestablecimiento;
    private Instant proximaLimpieza = Instant.MIN;

    public LimiteRecuperacionServiceImpl(Environment entorno, @Qualifier("recoveryRateClock") Clock reloj,
                                         OrigenRecuperacion origen) {
        this.reloj = reloj; this.origen = origen;
        long segundos = entorno.getProperty("huellago.recovery.rate.window-seconds", Long.class, 900L);
        long pausa = entorno.getProperty("huellago.recovery.rate.cooldown-seconds", Long.class, 60L);
        maxCorreo = entorno.getProperty("huellago.recovery.rate.account-limit", Integer.class, 3);
        maxIp = entorno.getProperty("huellago.recovery.rate.ip-limit", Integer.class, 20);
        capacidad = entorno.getProperty("huellago.recovery.rate.max-entries", Integer.class, 10000);
        maxIntentosRestablecimiento = entorno.getProperty("huellago.recovery.rate.reset-attempt-limit", Integer.class, 8);
        ventanaRestablecimiento = Duration.ofSeconds(entorno.getProperty("huellago.recovery.rate.reset-attempt-window-seconds", Long.class, 900L));
        if (segundos < 1 || pausa < 1 || pausa > segundos || maxCorreo < 1 || maxIp < 1 || capacidad < 2)
            throw new IllegalArgumentException("Configuración inválida del límite de recuperación");
        if (maxIntentosRestablecimiento < 1 || ventanaRestablecimiento.isZero() || ventanaRestablecimiento.isNegative())
            throw new IllegalArgumentException("Configuración inválida del límite de códigos de recuperación");
        ventana = Duration.ofSeconds(segundos); intervalo = Duration.ofSeconds(pausa);
    }

    @Override public void reservar(String correo) {
        String cuenta = ValidacionCuenta.correo(correo);
        if (cuenta == null || cuenta.isBlank()) throw new IllegalArgumentException("Correo requerido para reservar intento");
        String correoKey = "CUENTA:" + huella(cuenta);
        String ipKey = origen.ipActual().map(ip -> "IP:" + huella(ip)).orElse(null);
        synchronized (this) {
            Instant ahora = reloj.instant();
            if (!ahora.isBefore(proximaLimpieza)) limpiar(ahora);
            Deque<Instant> cuentaIntentos = vigentes(correoKey, ahora);
            Deque<Instant> ipIntentos = ipKey == null ? null : vigentes(ipKey, ahora);
            Instant permitirEn = ahora;
            if (cuentaIntentos != null && !cuentaIntentos.isEmpty()) {
                permitirEn = posterior(permitirEn, cuentaIntentos.peekLast().plus(intervalo));
                if (cuentaIntentos.size() >= maxCorreo)
                    permitirEn = posterior(permitirEn, cuentaIntentos.peekFirst().plus(ventana));
            }
            if (ipIntentos != null && ipIntentos.size() >= maxIp)
                permitirEn = posterior(permitirEn, ipIntentos.peekFirst().plus(ventana));
            if (permitirEn.isAfter(ahora)) throw excedido(ahora, permitirEn);
            int nuevas = (cuentaIntentos == null ? 1 : 0) + (ipKey != null && ipIntentos == null ? 1 : 0);
            if (intentos.size() + nuevas > capacidad) {
                limpiar(ahora);
                if (intentos.size() + nuevas > capacidad) throw new LimiteRecuperacionException(60);
            }
            // Se modifican AMBAS cuotas solo después de comprobar todo: un rechazo no extiende bloqueos.
            intentos.computeIfAbsent(correoKey, k -> new ArrayDeque<>()).addLast(ahora);
            if (ipKey != null) intentos.computeIfAbsent(ipKey, k -> new ArrayDeque<>()).addLast(ahora);
        }
    }

    @Override public void limitarIntentoRestablecimiento(String correo) {
        String cuenta = ValidacionCuenta.correo(correo);
        String cuentaKey = cuenta == null || cuenta.isBlank() ? null : "RESET-CUENTA:" + huella(cuenta);
        String ipKey = origen.ipActual().map(ip -> "RESET-IP:" + huella(ip)).orElse(null);
        synchronized (this) {
            Instant ahora = reloj.instant();
            Deque<Instant> porCuenta = cuentaKey == null ? null : vigentes(intentosRestablecimiento, cuentaKey, ahora);
            Deque<Instant> porIp = ipKey == null ? null : vigentes(intentosRestablecimiento, ipKey, ahora);
            if (porCuenta != null && porCuenta.size() >= maxIntentosRestablecimiento)
                throw new LimiteRecuperacionException(ventanaRestablecimiento.toSeconds());
            if (porIp != null && porIp.size() >= maxIntentosRestablecimiento * 3)
                throw new LimiteRecuperacionException(ventanaRestablecimiento.toSeconds());
            int nuevas = (cuentaKey != null && porCuenta == null ? 1 : 0) + (ipKey != null && porIp == null ? 1 : 0);
            if (intentosRestablecimiento.size() + nuevas > capacidad)
                throw new LimiteRecuperacionException(60);
            if (cuentaKey != null) intentosRestablecimiento.computeIfAbsent(cuentaKey, k -> new ArrayDeque<>()).addLast(ahora);
            if (ipKey != null) intentosRestablecimiento.computeIfAbsent(ipKey, k -> new ArrayDeque<>()).addLast(ahora);
        }
    }

    private Deque<Instant> vigentes(String key, Instant ahora) {
        Deque<Instant> cola = intentos.get(key);
        if (cola != null) {
            podar(cola, ahora);
            if (cola.isEmpty()) { intentos.remove(key); return null; }
        }
        return cola;
    }
    private Deque<Instant> vigentes(Map<String, Deque<Instant>> buckets, String key, Instant ahora) {
        Deque<Instant> cola = buckets.get(key);
        if (cola != null) {
            Instant corte = ahora.minus(ventanaRestablecimiento);
            while (!cola.isEmpty() && !cola.peekFirst().isAfter(corte)) cola.removeFirst();
            if (cola.isEmpty()) { buckets.remove(key); return null; }
        }
        return cola;
    }
    private void podar(Deque<Instant> cola, Instant ahora) {
        Instant corte = ahora.minus(ventana);
        while (!cola.isEmpty() && !cola.peekFirst().isAfter(corte)) cola.removeFirst();
    }
    private void limpiar(Instant ahora) {
        intentos.values().forEach(c -> podar(c, ahora));
        intentos.entrySet().removeIf(e -> e.getValue().isEmpty());
        intentosRestablecimiento.values().forEach(c -> {
            Instant corte = ahora.minus(ventanaRestablecimiento);
            while (!c.isEmpty() && !c.peekFirst().isAfter(corte)) c.removeFirst();
        });
        intentosRestablecimiento.entrySet().removeIf(e -> e.getValue().isEmpty());
        proximaLimpieza = ahora.plusSeconds(60);
    }
    @Scheduled(fixedDelay = 60000)
    public synchronized void limpiarExpirados() { limpiar(reloj.instant()); }

    private Instant posterior(Instant a, Instant b) { return a.isAfter(b) ? a : b; }
    private String huella(String valor) {
        try {
            return HexFormat.of().formatHex(java.security.MessageDigest.getInstance("SHA-256")
                    .digest(valor.getBytes(java.nio.charset.StandardCharsets.UTF_8)));
        } catch (java.security.NoSuchAlgorithmException error) { throw new IllegalStateException("SHA-256 no disponible"); }
    }
    private LimiteRecuperacionException excedido(Instant ahora, Instant permitirEn) {
        Duration espera = Duration.between(ahora, permitirEn);
        return new LimiteRecuperacionException(espera.getSeconds() + (espera.getNano() > 0 ? 1 : 0));
    }
}
