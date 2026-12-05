package com.huellago.backend.services;

public interface VerificacionCorreoService {
    void enviar(Long usuarioId, String correo, String proposito);
    void validar(Long usuarioId, String correo, String proposito, String codigo);
}
