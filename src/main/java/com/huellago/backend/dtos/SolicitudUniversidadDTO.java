package com.huellago.backend.dtos;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Pattern;
import jakarta.validation.constraints.Size;

public record SolicitudUniversidadDTO(
        @NotBlank @Size(min=3,max=180) String nombre,
        @NotBlank @Pattern(regexp="[A-Za-z]{2}") String pais,
        @NotBlank @Size(max=255) String sitioWeb) {}
