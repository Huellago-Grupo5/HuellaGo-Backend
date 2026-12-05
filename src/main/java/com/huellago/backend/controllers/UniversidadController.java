package com.huellago.backend.controllers;

import java.net.URI;
import java.util.List;
import java.util.Locale;

import org.springframework.http.ResponseEntity;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.web.bind.annotation.*;
import org.springframework.web.server.ResponseStatusException;
import org.springframework.http.HttpStatus;
import org.springframework.transaction.annotation.Transactional;
import jakarta.validation.Valid;

import com.huellago.backend.dtos.CorreoInstitucionalDTO;
import com.huellago.backend.dtos.SolicitudUniversidadDTO;
import com.huellago.backend.dtos.SolicitarCodigoCorreoDTO;
import com.huellago.backend.entities.RolInstitucional;
import com.huellago.backend.repositories.UsuarioInstitucionRepository;
import com.huellago.backend.security.UserSecurity;
import com.huellago.backend.services.VerificacionCorreoService;

@RestController
@RequestMapping("/instituciones")
public class UniversidadController {
    private final JdbcTemplate jdbc;
    private final VerificacionCorreoService verificacion;
    private final UsuarioInstitucionRepository afiliaciones;

    public UniversidadController(JdbcTemplate jdbc, VerificacionCorreoService verificacion,
            UsuarioInstitucionRepository afiliaciones) {
        this.jdbc = jdbc; this.verificacion = verificacion; this.afiliaciones = afiliaciones;
    }

    @GetMapping("/universidades")
    public List<Universidad> buscar(@RequestParam(defaultValue="") String q) {
        String filtro = "%" + q.trim().toLowerCase(Locale.ROOT) + "%";
        return jdbc.query("SELECT id,nombre,pais,siglas FROM instituciones WHERE tipo='UNIVERSIDAD' "
                        + "AND lower(nombre) LIKE ? ORDER BY nombre",
                (rs, n) -> new Universidad(rs.getLong("id"), rs.getString("nombre"), rs.getString("pais"), rs.getString("siglas")), filtro);
    }

    /** Afiliación estudiantil sin correo ni códigos; solo administra el vínculo del usuario autenticado. */
    @Transactional
    @PostMapping("/universidades/{id}/unirse")
    public ResponseEntity<Afiliacion> unirse(@PathVariable long id,
            @AuthenticationPrincipal UserSecurity principal) {
        long usuarioId = principal.getUser().getId();
        // Serializa cambios simultáneos de universidad para una misma cuenta.
        jdbc.queryForObject("SELECT id FROM usuarios WHERE id=? FOR UPDATE", Long.class, usuarioId);
        Universidad universidad = jdbc.query("SELECT id,nombre,pais,siglas FROM instituciones "
                        + "WHERE id=? AND tipo='UNIVERSIDAD'",
                (rs, n) -> new Universidad(rs.getLong("id"), rs.getString("nombre"), rs.getString("pais"), rs.getString("siglas")), id)
                .stream().findFirst().orElseThrow(() -> new ResponseStatusException(HttpStatus.NOT_FOUND, "Universidad no encontrada"));

        var existente = jdbc.query("SELECT id,estado,fecha_afiliacion FROM usuarios_instituciones "
                        + "WHERE usuario_id=? AND institucion_id=? FOR UPDATE",
                (rs, n) -> new Vinculo(rs.getLong("id"), rs.getString("estado"), rs.getTimestamp("fecha_afiliacion").toLocalDateTime()),
                usuarioId, id).stream().findFirst();
        if (existente.isPresent() && "ACTIVA".equals(existente.get().estado())) {
            return ResponseEntity.ok(new Afiliacion(id, universidad.nombre(), "UNIVERSIDAD", "MIEMBRO",
                    "ACTIVA", existente.get().fecha(), universidad.siglas()));
        }

        jdbc.update("UPDATE usuarios_instituciones ui SET estado='INACTIVA' FROM instituciones i "
                + "WHERE ui.institucion_id=i.id AND ui.usuario_id=? AND ui.estado='ACTIVA' "
                + "AND i.tipo='UNIVERSIDAD' AND ui.institucion_id<>?", usuarioId, id);
        java.time.LocalDateTime ahora = java.time.LocalDateTime.now();
        if (existente.isPresent()) {
            jdbc.update("UPDATE usuarios_instituciones SET estado='ACTIVA',rol='MIEMBRO',grupo_id=NULL,fecha_afiliacion=? WHERE id=?",
                    ahora, existente.get().id());
        } else {
            jdbc.update("INSERT INTO usuarios_instituciones(usuario_id,institucion_id,rol,grupo_id,fecha_afiliacion,estado) "
                    + "VALUES (?,?,'MIEMBRO',NULL,?,'ACTIVA')", usuarioId, id, ahora);
        }
        return ResponseEntity.ok(new Afiliacion(id, universidad.nombre(), "UNIVERSIDAD", "MIEMBRO",
                "ACTIVA", ahora, universidad.siglas()));
    }

    /** Ranking agregado: suma puntos sin revelar identidades ni filtrar por visibilidad comunitaria. */
    @GetMapping("/universidades/ranking")
    public List<FilaRankingUniversidad> rankingUniversidades() {
        return jdbc.query(rankingUniversidadesSql(), (rs, n) -> new FilaRankingUniversidad(
                rs.getInt("posicion"), rs.getLong("universidad_id"), rs.getString("nombre"),
                rs.getString("siglas"), rs.getLong("estudiantes"), rs.getLong("eco_puntos")));
    }

    @GetMapping("/universidades/{id}/ranking")
    public RankingUniversidad ranking(@PathVariable long id) {
        return jdbc.query("WITH afiliados AS (SELECT DISTINCT ui.institucion_id, ui.usuario_id, COALESCE(u.eco_puntos,0)::bigint AS puntos "
                        + "FROM usuarios_instituciones ui JOIN instituciones i ON i.id=ui.institucion_id "
                        + "JOIN usuarios u ON u.id=ui.usuario_id WHERE i.tipo='UNIVERSIDAD' AND ui.estado='ACTIVA'), "
                        + "totales AS (SELECT i.id,i.nombre,COUNT(a.usuario_id)::bigint AS estudiantes,COALESCE(SUM(a.puntos),0)::bigint AS puntos "
                        + "FROM instituciones i LEFT JOIN afiliados a ON a.institucion_id=i.id "
                        + "WHERE i.tipo='UNIVERSIDAD' GROUP BY i.id,i.nombre), "
                        + "orden AS (SELECT id,puntos,ROW_NUMBER() OVER(ORDER BY puntos DESC,estudiantes DESC,lower(nombre),id)::integer AS posicion,COUNT(*) OVER() AS total FROM totales) "
                        + "SELECT id,puntos,posicion,total FROM orden WHERE id=?",
                (rs, n) -> new RankingUniversidad(rs.getLong("id"), rs.getLong("puntos"),
                        rs.getInt("posicion"), rs.getInt("total")), id)
                .stream().findFirst().orElseThrow(() -> new ResponseStatusException(HttpStatus.NOT_FOUND, "Universidad no encontrada"));
    }

    private static String rankingUniversidadesSql() {
        return "WITH afiliados AS (SELECT DISTINCT ui.institucion_id, ui.usuario_id, COALESCE(u.eco_puntos,0)::bigint AS puntos "
                + "FROM usuarios_instituciones ui JOIN instituciones i ON i.id=ui.institucion_id "
                + "JOIN usuarios u ON u.id=ui.usuario_id WHERE i.tipo='UNIVERSIDAD' AND ui.estado='ACTIVA'), "
                + "totales AS (SELECT i.id, i.nombre, i.siglas, COUNT(a.usuario_id)::bigint AS estudiantes, "
                + "COALESCE(SUM(a.puntos),0)::bigint AS eco_puntos FROM instituciones i "
                + "LEFT JOIN afiliados a ON a.institucion_id=i.id WHERE i.tipo='UNIVERSIDAD' "
                + "GROUP BY i.id,i.nombre,i.siglas), "
                + "orden AS (SELECT ROW_NUMBER() OVER(ORDER BY eco_puntos DESC, estudiantes DESC, lower(nombre), id)::integer AS posicion, "
                + "id,nombre,siglas,estudiantes,eco_puntos FROM totales) "
                + "SELECT posicion,id AS universidad_id,nombre,siglas,estudiantes,eco_puntos FROM orden ORDER BY posicion";
    }

    @PostMapping("/universidades/{id}/codigo")
    public ResponseEntity<Void> solicitarCodigo(@PathVariable long id, @Valid @RequestBody SolicitarCodigoCorreoDTO dto,
            @AuthenticationPrincipal UserSecurity principal) {
        var usuario = principal.getUser();
        validarDominio(id, dto.correo());
        if (afiliaciones.existsByUsuario_IdAndInstitucion_IdAndEstado(usuario.getId(), id, "ACTIVA")) {
            throw new ResponseStatusException(HttpStatus.CONFLICT, "Ya tienes una afiliación con esta universidad");
        }
        verificacion.enviar(usuario.getId(), dto.correo(), proposito(id));
        return ResponseEntity.accepted().build();
    }

    @Transactional
    @PostMapping("/universidades/{id}/afiliar")
    public ResponseEntity<Afiliacion> afiliar(@PathVariable long id, @Valid @RequestBody CorreoInstitucionalDTO dto,
            @AuthenticationPrincipal UserSecurity principal) {
        var usuario = principal.getUser();
        validarDominio(id, dto.correo());
        if (afiliaciones.existsByUsuario_IdAndInstitucion_IdAndEstado(usuario.getId(), id, "ACTIVA")) {
            throw new ResponseStatusException(HttpStatus.CONFLICT, "Ya tienes una afiliación con esta universidad");
        }
        verificacion.validar(usuario.getId(), dto.correo(), proposito(id), dto.codigo());
        try {
            jdbc.update("INSERT INTO usuarios_instituciones(usuario_id,institucion_id,rol,fecha_afiliacion,estado) "
                    + "VALUES (?,?,'MIEMBRO',now(),'ACTIVA')", usuario.getId(), id);
        } catch (org.springframework.dao.DataIntegrityViolationException e) {
            throw new ResponseStatusException(HttpStatus.CONFLICT, "Ya tienes una afiliación con esta universidad");
        }
        Universidad universidad = jdbc.query("SELECT id,nombre,pais,siglas FROM instituciones WHERE id=?",
                (rs, n) -> new Universidad(rs.getLong("id"), rs.getString("nombre"), rs.getString("pais"), rs.getString("siglas")), id)
                .stream().findFirst().orElseThrow();
        return ResponseEntity.created(URI.create("/instituciones/me"))
                .body(new Afiliacion(id, universidad.nombre(), "UNIVERSIDAD", "MIEMBRO", "ACTIVA",
                        java.time.LocalDateTime.now(), universidad.siglas()));
    }

    @PostMapping("/universidades/solicitudes")
    public ResponseEntity<SolicitudCreada> solicitar(@Valid @RequestBody SolicitudUniversidadDTO dto,
            @AuthenticationPrincipal UserSecurity principal) {
        URI sitio;
        try { sitio = URI.create(dto.sitioWeb().trim()); }
        catch (IllegalArgumentException e) { throw new ResponseStatusException(HttpStatus.BAD_REQUEST, "Sitio web inválido"); }
        if (sitio.getHost() == null || sitio.getUserInfo() != null || sitio.getQuery() != null || sitio.getFragment() != null
                || !("https".equalsIgnoreCase(sitio.getScheme()) || "http".equalsIgnoreCase(sitio.getScheme()))) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST, "Ingresa un sitio web institucional válido");
        }
        Long id;
        try {
            id = jdbc.queryForObject("INSERT INTO solicitudes_universidad(usuario_id,nombre,pais,sitio_web) "
                    + "VALUES (?,?,?,?) RETURNING id", Long.class, principal.getUser().getId(), dto.nombre().trim(),
                    dto.pais().toUpperCase(Locale.ROOT), sitio.toString());
        } catch (org.springframework.dao.DataIntegrityViolationException e) {
            throw new ResponseStatusException(HttpStatus.CONFLICT,
                    "Ya existe una solicitud pendiente para esa universidad");
        }
        return ResponseEntity.created(URI.create("/instituciones/universidades/solicitudes/" + id))
                .body(new SolicitudCreada(id, "PENDIENTE"));
    }

    private void validarDominio(long id, String correo) {
        String email = correo.trim().toLowerCase(Locale.ROOT);
        int at = email.lastIndexOf('@');
        if (at <= 0 || at == email.length()-1) throw new ResponseStatusException(HttpStatus.BAD_REQUEST, "Correo inválido");
        String dominio = email.substring(at + 1);
        Integer match = jdbc.queryForObject("SELECT count(*) FROM dominios_institucion d "
                + "JOIN instituciones i ON i.id=d.institucion_id WHERE i.id=? AND i.tipo='UNIVERSIDAD' AND d.dominio=?",
                Integer.class, id, dominio);
        if (match == null || match == 0) throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                "El dominio del correo no está autorizado para esta universidad");
    }

    private static String proposito(long id) { return "UNI:" + id; }
    public record Universidad(Long id, String nombre, String pais, String siglas) {}
    public record Afiliacion(Long id, String nombre, String tipo, String rol, String estado,
            java.time.LocalDateTime fechaAfiliacion, String siglas) {}
    public record RankingUniversidad(Long universidadId, long ecoPuntos, int posicion, int totalUniversidades) {}
    public record FilaRankingUniversidad(int posicion, long universidadId, String nombre, String siglas,
            long estudiantes, long ecoPuntos) {}
    private record Vinculo(long id, String estado, java.time.LocalDateTime fecha) {}
    public record SolicitudCreada(Long id, String estado) {}
}
