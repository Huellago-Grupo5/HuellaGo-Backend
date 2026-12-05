-- HuellaGo: datos ficticios integrales para las bases huellagodb y huellagodb_hu29_test.
-- PostgresProjectInitializer lo ejecuta tras Hibernate, en una transacción. Es el único script SQL de inicialización.
-- Los catálogos y marcadores de prueba evitan duplicar registros al reiniciar.
-- Las cuentas hg.integral.NN@example.invalid usan hashes de contraseña ficticios para desarrollo.
-- Este archivo no contiene JWT, sesiones ni inferencias atribuidas a Ollama.
-- Los calculos historicos insertados son escenarios sinteticos, no mediciones.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '180s';
SET LOCAL client_encoding = 'UTF8';

-- Esquema auxiliar de verificación y catálogo institucional. Hibernate crea y actualiza
-- las tablas modeladas por JPA antes de ejecutar este archivo.
ALTER TABLE usuarios ADD COLUMN IF NOT EXISTS correo_verificado boolean DEFAULT true;
UPDATE usuarios SET correo_verificado = true WHERE correo_verificado IS NULL;
ALTER TABLE usuarios ALTER COLUMN correo_verificado SET DEFAULT true;
ALTER TABLE usuarios ALTER COLUMN correo_verificado SET NOT NULL;

ALTER TABLE instituciones ALTER COLUMN identificador_fiscal DROP NOT NULL;
ALTER TABLE instituciones ALTER COLUMN correo_contacto DROP NOT NULL;
ALTER TABLE instituciones ADD COLUMN IF NOT EXISTS siglas varchar(30);
UPDATE instituciones SET siglas = CASE lower(nombre)
    WHEN lower('Universidad Peruana de Ciencias Aplicadas') THEN 'UPC'
    WHEN lower('Pontificia Universidad Católica del Perú') THEN 'PUCP'
    WHEN lower('Universidad Nacional Mayor de San Marcos') THEN 'UNMSM'
    WHEN lower('Universidad de Lima') THEN 'ULIMA'
    WHEN lower('Universidad Nacional de Ingeniería') THEN 'UNI'
    ELSE siglas END
WHERE tipo='UNIVERSIDAD' AND siglas IS NULL;

-- Conserva todos los vínculos. Para universidades heredadas, la afiliación más reciente queda activa.
ALTER TABLE usuarios_instituciones ADD COLUMN IF NOT EXISTS estado varchar(20);
WITH usuarios_por_reparar AS (
    SELECT DISTINCT ui.usuario_id FROM usuarios_instituciones ui
    JOIN instituciones i ON i.id=ui.institucion_id
    WHERE i.tipo='UNIVERSIDAD' AND ui.estado IS NULL
), ordenados AS (
    SELECT ui.id, row_number() OVER (PARTITION BY ui.usuario_id ORDER BY ui.fecha_afiliacion DESC, ui.id DESC) AS posicion
    FROM usuarios_instituciones ui JOIN instituciones i ON i.id=ui.institucion_id
    JOIN usuarios_por_reparar u ON u.usuario_id=ui.usuario_id
    WHERE i.tipo='UNIVERSIDAD'
)
UPDATE usuarios_instituciones ui SET estado=CASE WHEN o.posicion=1 THEN 'ACTIVA' ELSE 'INACTIVA' END
FROM ordenados o WHERE o.id=ui.id;
UPDATE usuarios_instituciones SET estado='ACTIVA' WHERE estado IS NULL;
ALTER TABLE usuarios_instituciones ALTER COLUMN estado SET DEFAULT 'ACTIVA';
ALTER TABLE usuarios_instituciones ALTER COLUMN estado SET NOT NULL;
CREATE INDEX IF NOT EXISTS ix_usuarios_instituciones_usuario_estado
    ON usuarios_instituciones(usuario_id,estado,institucion_id);
DO $afiliacion_estado$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname='ck_usuarios_instituciones_estado'
                   AND conrelid='usuarios_instituciones'::regclass) THEN
        ALTER TABLE usuarios_instituciones ADD CONSTRAINT ck_usuarios_instituciones_estado
            CHECK (estado IN ('ACTIVA','INACTIVA'));
    END IF;
END
$afiliacion_estado$;

CREATE TABLE IF NOT EXISTS codigos_verificacion_correo (
    id bigserial PRIMARY KEY,
    usuario_id bigint NOT NULL REFERENCES usuarios(id) ON DELETE CASCADE,
    correo varchar(254) NOT NULL,
    proposito varchar(30) NOT NULL,
    codigo_hash varchar(100) NOT NULL,
    creado_en timestamptz NOT NULL DEFAULT now(),
    vence_en timestamptz NOT NULL,
    intentos integer NOT NULL DEFAULT 0 CHECK (intentos >= 0),
    enviado_en timestamptz NOT NULL DEFAULT now(),
    usado_en timestamptz
);
CREATE INDEX IF NOT EXISTS ix_codigos_verificacion_usuario_proposito
    ON codigos_verificacion_correo(usuario_id, proposito, creado_en DESC);

CREATE TABLE IF NOT EXISTS dominios_institucion (
    id bigserial PRIMARY KEY,
    institucion_id bigint NOT NULL REFERENCES instituciones(id) ON DELETE CASCADE,
    dominio varchar(190) NOT NULL,
    UNIQUE (institucion_id, dominio)
);

CREATE TABLE IF NOT EXISTS solicitudes_universidad (
    id bigserial PRIMARY KEY,
    usuario_id bigint NOT NULL REFERENCES usuarios(id) ON DELETE RESTRICT,
    nombre varchar(180) NOT NULL,
    pais varchar(2) NOT NULL,
    sitio_web varchar(255) NOT NULL,
    estado varchar(20) NOT NULL DEFAULT 'PENDIENTE'
        CHECK (estado IN ('PENDIENTE', 'APROBADA', 'RECHAZADA')),
    creada_en timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS ix_solicitudes_universidad_estado ON solicitudes_universidad(estado, creada_en);
CREATE UNIQUE INDEX IF NOT EXISTS uk_solicitud_universidad_pendiente_usuario_nombre
    ON solicitudes_universidad(usuario_id, lower(nombre)) WHERE estado='PENDIENTE';

-- Catálogo oficial inicial, sin identificadores fiscales ni correos de contacto inventados.
-- El bloqueo de inicialización y NOT EXISTS evitan duplicados en ejecuciones repetidas.
INSERT INTO instituciones(tipo, nombre, siglas, pais, identificador_fiscal, correo_contacto, fecha_registro)
SELECT 'UNIVERSIDAD', v.nombre, v.siglas, 'PE', NULL, NULL, now()
FROM (VALUES
    ('Universidad Peruana de Ciencias Aplicadas','UPC'),
    ('Pontificia Universidad Católica del Perú','PUCP'),
    ('Universidad Nacional Mayor de San Marcos','UNMSM'),
    ('Universidad de Lima','ULIMA'),
    ('Universidad Nacional de Ingeniería','UNI')
) AS v(nombre,siglas)
WHERE NOT EXISTS (
    SELECT 1 FROM instituciones i
    WHERE i.tipo = 'UNIVERSIDAD' AND i.pais = 'PE' AND lower(i.nombre) = lower(v.nombre)
);

INSERT INTO dominios_institucion(institucion_id, dominio)
SELECT i.id, d.dominio
FROM (VALUES
    ('Universidad Peruana de Ciencias Aplicadas', 'upc.edu.pe'),
    ('Pontificia Universidad Católica del Perú', 'pucp.edu.pe'),
    ('Pontificia Universidad Católica del Perú', 'pucp.pe'),
    ('Universidad Nacional Mayor de San Marcos', 'unmsm.edu.pe'),
    ('Universidad de Lima', 'aloe.ulima.edu.pe'),
    ('Universidad Nacional de Ingeniería', 'uni.pe')
) AS d(nombre, dominio)
JOIN instituciones i ON i.tipo = 'UNIVERSIDAD' AND i.pais = 'PE'
    AND lower(i.nombre) = lower(d.nombre)
ON CONFLICT (institucion_id, dominio) DO NOTHING;

-- Renombra únicamente la cuenta demo fija si conserva el nombre genérico inicial.
UPDATE usuarios SET nombres='Cecilia', apellidos='Rojas'
WHERE lower(correo)='demo@huellago.test' AND nombres='Usuario Demo' AND apellidos='HuellaGo';

DO $huellago$
DECLARE
v_n integer;
    v_j integer;
    v_k integer;
    v_uid bigint;
    v_iid bigint;
    v_gid bigint;
    v_rid integer;
    v_urid integer;
    v_recomendacion_id integer;
    v_ids_usuario bigint[] := ARRAY[]::bigint[];
    v_ids_institucion bigint[] := ARRAY[]::bigint[];
    v_ids_grupo bigint[] := ARRAY[]::bigint[];
    v_ids_recomendacion integer[] := ARRAY[]::integer[];
    v_ids_asociacion integer[] := ARRAY[]::integer[];
    v_ids_campana integer[] := ARRAY[]::integer[];
    v_categoria_transporte bigint;
    v_categoria_energia bigint;
    v_categoria_alimentacion bigint;
    v_categoria_residuos bigint;
    v_objetivo_id bigint;
    v_medio text;
    v_vivienda text;
    v_fuente text;
    v_dieta text;
    v_plasticos text;
    v_km numeric;
    v_km_historico numeric;
    v_kwh numeric;
    v_personas integer;
    v_recicla integer;
    v_factor_medio numeric;
    v_factor_vivienda numeric;
    v_factor_fuente numeric;
    v_transporte numeric(38,2);
    v_energia numeric(38,2);
    v_alimentacion numeric(38,2);
    v_residuos numeric(38,2);
    v_factores text := 'transporte.bicicleta=0;transporte.caminando=0;transporte.bus=0.05;transporte.auto=0.12;transporte.moto=0.08;energia.casa=1.2;energia.departamento=0.8;energia.electricidad=1;energia.gas=0.85;energia.solar=0.25;energia.personas=0.25;energia.kwh=0.23825;alimentacion.vegana=0.3;alimentacion.vegetariana=0.5;alimentacion.mixta=1;residuos.bajo=0.2;residuos.medio=0.5;residuos.alto=0.9;residuos.recicla=0.7';
    v_correo text;
    v_nombre_reto text;
    v_nombre_institucion text;
    v_total integer;
    v_hash_prueba text := '$2a$10$LG2eDhPjWKZnURCcK1OkKujLR2U2gxc.msgIYoZWqPGFw/6q4y2A.';
BEGIN
    IF current_setting('huellago.db.load_demo_data', true) IS DISTINCT FROM 'true' THEN
        RETURN;
    END IF;

    IF current_database() NOT IN ('huellagodb', 'huellagodb_hu29_test') THEN
        RAISE EXCEPTION 'Destino no autorizado: % (usar huellagodb o huellagodb_hu29_test)', current_database();
END IF;
    PERFORM pg_advisory_xact_lock(hashtext('HuellaGo_Datos_Prueba_Completos_v1'));

    -- Catálogos base recuperados de la versión original de data.sql.
    -- Los INSERT son idempotentes y se ejecutan bajo el bloqueo de esta transacción.
    INSERT INTO categorias_habito (nombre, descripcion)
    SELECT 'Transporte', 'Hábitos relacionados con medios de transporte y movilidad'
    WHERE NOT EXISTS (SELECT 1 FROM categorias_habito
                      WHERE LOWER(translate(nombre, 'áéíóúÁÉÍÓÚ', 'aeiouAEIOU')) = LOWER('Transporte'));

    INSERT INTO categorias_habito (nombre, descripcion)
    SELECT 'Energía', 'Hábitos relacionados con el consumo de energía'
    WHERE NOT EXISTS (SELECT 1 FROM categorias_habito
                      WHERE LOWER(translate(nombre, 'áéíóúÁÉÍÓÚ', 'aeiouAEIOU')) = LOWER(translate('Energía', 'áéíóúÁÉÍÓÚ', 'aeiouAEIOU')));

    INSERT INTO categorias_habito (nombre, descripcion)
    SELECT 'Alimentación', 'Hábitos relacionados con alimentación'
    WHERE NOT EXISTS (SELECT 1 FROM categorias_habito
                      WHERE LOWER(translate(nombre, 'áéíóúÁÉÍÓÚ', 'aeiouAEIOU')) = LOWER(translate('Alimentación', 'áéíóúÁÉÍÓÚ', 'aeiouAEIOU')));

    INSERT INTO categorias_habito (nombre, descripcion)
    SELECT 'Residuos', 'Hábitos relacionados con generación y manejo de residuos'
    WHERE NOT EXISTS (SELECT 1 FROM categorias_habito
                      WHERE LOWER(translate(nombre, 'áéíóúÁÉÍÓÚ', 'aeiouAEIOU')) = LOWER('Residuos'));

    INSERT INTO insignias (nombre, descripcion, imagen_url, puntos_requeridos)
    SELECT 'Primer paso verde', 'Comenzaste a sumar eco-puntos con acciones sostenibles.', '/img/primer-paso-verde.png', 10
    WHERE NOT EXISTS (SELECT 1 FROM insignias WHERE nombre = 'Primer paso verde');

    INSERT INTO insignias (nombre, descripcion, imagen_url, puntos_requeridos)
    SELECT 'Eco aprendiz', 'Alcanzaste 50 eco-puntos con tus acciones sostenibles.', '/img/eco-aprendiz.png', 50
    WHERE NOT EXISTS (SELECT 1 FROM insignias WHERE nombre = 'Eco aprendiz');

    INSERT INTO insignias (nombre, descripcion, imagen_url, puntos_requeridos)
    SELECT 'Guardián verde', 'Alcanzaste 100 eco-puntos y demostraste tu compromiso ambiental.', '/img/guardian-verde.png', 100
    WHERE NOT EXISTS (SELECT 1 FROM insignias WHERE nombre = 'Guardián verde');

    INSERT INTO insignias (nombre, descripcion, imagen_url, puntos_requeridos)
    SELECT 'Héroe ecológico', 'Alcanzaste 250 eco-puntos.', '/img/heroe-ecologico.png', 250
    WHERE NOT EXISTS (SELECT 1 FROM insignias WHERE nombre = 'Héroe ecológico');

    INSERT INTO insignias (nombre, descripcion, imagen_url, puntos_requeridos)
    SELECT 'Maestro sostenible', 'Alcanzaste 500 eco-puntos.', '/img/maestro-sostenible.png', 500
    WHERE NOT EXISTS (SELECT 1 FROM insignias WHERE nombre = 'Maestro sostenible');

    INSERT INTO insignias (nombre, descripcion, imagen_url, puntos_requeridos)
    SELECT 'Reto de transporte completado', 'Completaste un reto individual de Transporte.', '/img/reto-transporte-completado.png', NULL
    WHERE NOT EXISTS (SELECT 1 FROM insignias WHERE nombre = 'Reto de transporte completado');

    INSERT INTO insignias (nombre, descripcion, imagen_url, puntos_requeridos)
    SELECT 'Reto de energía completado', 'Completaste un reto individual de Energía.', '/img/reto-energia-completado.png', NULL
    WHERE NOT EXISTS (SELECT 1 FROM insignias WHERE nombre = 'Reto de energía completado');

    INSERT INTO objetivos_ambientales (nombre, descripcion)
    SELECT datos.nombre, datos.descripcion
    FROM (VALUES
        ('Reducir emisiones del transporte', 'Usar medios de transporte con menor impacto ambiental.'),
        ('Ahorrar energia', 'Reducir el consumo de energia en el hogar.'),
        ('Mejorar mi alimentacion', 'Elegir alimentos con menor huella ambiental.'),
        ('Reducir y reciclar residuos', 'Disminuir la generacion de residuos y reciclar correctamente.')
    ) AS datos(nombre, descripcion)
    WHERE NOT EXISTS (SELECT 1 FROM objetivos_ambientales o WHERE o.nombre = datos.nombre);

    -- Repeticion: no insertar ni modificar. Una carga parcial o un conflicto se rechazan.
SELECT count(*) INTO v_total FROM usuarios u WHERE u.correo LIKE 'hg.integral.%@example.invalid';
IF v_total <> 0 THEN
        IF v_total <> 30 OR
           (SELECT count(*) FROM instituciones i WHERE i.identificador_fiscal LIKE 'HG-INTEGRAL-%') <> 3 OR
           (SELECT count(*) FROM grupos_institucionales g WHERE g.nombre LIKE 'HG Integral %') <> 6 OR
           (SELECT count(*) FROM usuarios_instituciones ui JOIN usuarios u ON u.id=ui.usuario_id WHERE u.correo LIKE 'hg.integral.%@example.invalid') < 27 OR
           (SELECT count(*) FROM recomendaciones_ia r WHERE r.titulo LIKE 'HG Integral: %') <> 4 OR
           (SELECT count(*) FROM usuarios_recomendaciones_ia ur JOIN usuarios u ON u.id=ur.usuario_id WHERE u.correo LIKE 'hg.integral.%@example.invalid') < 18 THEN
            RAISE EXCEPTION 'Carga integral parcial o marcas en conflicto: revise manualmente; no se insertó nada';
END IF;
        RAISE NOTICE 'Carga integral ya presente y coherente en sus marcadores principales: cero inserciones';
        RETURN;
END IF;
    IF EXISTS (SELECT 1 FROM instituciones i WHERE i.identificador_fiscal LIKE 'HG-INTEGRAL-%')
       OR EXISTS (SELECT 1 FROM recomendaciones_ia r WHERE r.titulo LIKE 'HG Integral: %')
       OR EXISTS (SELECT 1 FROM retos r WHERE r.titulo LIKE 'HG Integral: %') THEN
        RAISE EXCEPTION 'Marcas HG Integral reservadas ya ocupadas: cero inserciones';
END IF;

SELECT c.id INTO v_categoria_transporte FROM categorias_habito c WHERE c.nombre='Transporte';
SELECT c.id INTO v_categoria_energia FROM categorias_habito c WHERE c.nombre='Energía';
SELECT c.id INTO v_categoria_alimentacion FROM categorias_habito c WHERE c.nombre='Alimentación';
SELECT c.id INTO v_categoria_residuos FROM categorias_habito c WHERE c.nombre='Residuos';
IF v_categoria_transporte IS NULL OR v_categoria_energia IS NULL OR v_categoria_alimentacion IS NULL OR v_categoria_residuos IS NULL THEN
        RAISE EXCEPTION 'Faltan categorías del catálogo de hábitos';
END IF;
    IF (SELECT count(*) FROM objetivos_ambientales o WHERE o.nombre IN
                                                           ('Ahorrar energia','Reducir emisiones del transporte','Mejorar mi alimentacion','Reducir y reciclar residuos')) <> 4 THEN
        RAISE EXCEPTION 'Faltan objetivos ambientales existentes';
END IF;
    IF (SELECT count(*) FROM insignias i WHERE i.nombre IN
                                               ('Primer paso verde','Eco aprendiz','Guardián verde','Héroe ecológico','Maestro sostenible','Reto de transporte completado','Reto de energía completado')) <> 7 THEN
        RAISE EXCEPTION 'Faltan insignias existentes';
END IF;

    -- 30 personas ficticias. El nivel sigue la regla actual: eco_puntos / 100 + 1.
FOR v_n IN 1..30 LOOP
        v_correo := 'hg.integral.' || lpad(v_n::text,2,'0') || '@example.invalid';
INSERT INTO usuarios AS nuevo_usuario(nombres,apellidos,correo,contrasena,eco_puntos,nivel,
                             notificaciones_activas,visibilidad_comunidad,fecha_creacion,fecha_actualizacion)
VALUES (CASE WHEN v_n IN (1,11,21) THEN 'Administrador' ELSE 'Usuario' END,
    'Integral ' || lpad(v_n::text,2,'0'),v_correo,v_hash_prueba,
    CASE v_n WHEN 1 THEN 90 WHEN 2 THEN 120 WHEN 3 THEN 50 WHEN 4 THEN 250
    WHEN 5 THEN 0 WHEN 6 THEN 500 ELSE (v_n % 6)*25 END,
    (CASE v_n WHEN 1 THEN 90 WHEN 2 THEN 120 WHEN 3 THEN 50 WHEN 4 THEN 250
    WHEN 5 THEN 0 WHEN 6 THEN 500 ELSE (v_n % 6)*25 END)/100+1,
    v_n % 5 <> 0,v_n % 6 <> 0, TIMESTAMP '2026-04-01 10:00:00',TIMESTAMP '2026-04-01 10:00:00')
    RETURNING nuevo_usuario.id INTO v_uid;
v_ids_usuario := array_append(v_ids_usuario,v_uid);
SELECT o.id INTO v_objetivo_id FROM objetivos_ambientales o WHERE o.nombre =
                                                                  (ARRAY['Ahorrar energia','Reducir emisiones del transporte','Mejorar mi alimentacion','Reducir y reciclar residuos'])[(v_n-1)%4+1];
INSERT INTO usuarios_objetivos_ambientales(usuario_id,objetivo_id) VALUES(v_uid,v_objetivo_id);
END LOOP;

    -- Tres instituciones y dos agrupaciones por institución; 9 afiliados cada una.
FOR v_j IN 1..3 LOOP
        v_nombre_institucion := (ARRAY['Universidad Horizonte Verde','Instituto Eco Andino','Campus Futuro Circular'])[v_j];
INSERT INTO instituciones AS nueva_institucion(tipo,nombre,pais,identificador_fiscal,correo_contacto,fecha_registro)
VALUES('UNIVERSIDAD',v_nombre_institucion,'PE','HG-INTEGRAL-'||v_j,
    'institucion'||v_j||'@hg-integral.example.invalid',TIMESTAMP '2026-04-02 09:00:00')
    RETURNING nueva_institucion.id INTO v_iid;
v_ids_institucion := array_append(v_ids_institucion,v_iid);
INSERT INTO grupos_institucionales AS nuevo_grupo(institucion_id,tipo,nombre)
VALUES(v_iid,'EQUIPO','HG Integral Equipo '||v_j) RETURNING nuevo_grupo.id INTO v_gid;
v_ids_grupo := array_append(v_ids_grupo,v_gid);
INSERT INTO grupos_institucionales AS nuevo_grupo(institucion_id,tipo,nombre)
VALUES(v_iid,'FACULTAD','HG Integral Facultad '||v_j) RETURNING nuevo_grupo.id INTO v_gid;
v_ids_grupo := array_append(v_ids_grupo,v_gid);
FOR v_k IN 1..9 LOOP
            v_n := (v_j-1)*10+v_k;
INSERT INTO usuarios_instituciones(usuario_id,institucion_id,rol,grupo_id,fecha_afiliacion)
VALUES(v_ids_usuario[v_n],v_iid,CASE WHEN v_k=1 THEN 'ADMIN_INSTITUCIONAL' ELSE 'MIEMBRO' END,
       CASE WHEN v_k<=5 THEN v_ids_grupo[2*v_j-1] ELSE v_ids_grupo[2*v_j] END,
       TIMESTAMP '2026-04-03 10:00:00');
END LOOP;
END LOOP;
    -- Usuarios 10, 20 y 30 quedan sin afiliación para ensayar invitaciones por endpoint.

    -- Hábitos válidos y variados; cada décimo usuario queda deliberadamente incompleto.
    -- No se inventa el campo opcional consumoKwhDiario en fuentes Gas o Solar.
FOR v_n IN 1..30 LOOP
        v_uid := v_ids_usuario[v_n];
        v_medio := CASE v_n%5 WHEN 0 THEN 'Auto' WHEN 1 THEN 'Auto' WHEN 2 THEN 'Bus'
                         WHEN 3 THEN 'Auto' ELSE 'Moto' END;
        v_km := CASE v_n%5 WHEN 0 THEN 700 WHEN 1 THEN 80 WHEN 2 THEN 160 WHEN 3 THEN 400 ELSE 120 END;
        v_vivienda := CASE WHEN v_n%2=0 THEN 'Casa' ELSE 'Departamento' END;
        v_fuente := CASE v_n%4 WHEN 0 THEN 'Gas' WHEN 1 THEN 'Solar' ELSE 'Electricidad' END;
        v_personas := 1+v_n%4;
        v_kwh := 4+v_n%3;
        v_dieta := CASE v_n%3 WHEN 0 THEN 'Vegana' WHEN 1 THEN 'Vegetariana' ELSE 'Mixta' END;
        v_plasticos := CASE v_n%3 WHEN 0 THEN 'Bajo' WHEN 1 THEN 'Medio' ELSE 'Alto' END;
        v_recicla := CASE WHEN v_n%2=0 THEN 1 ELSE 0 END;
        IF v_n%10=0 THEN
            INSERT INTO habitos(usuario_id,categoria_id,nombre,valor,unidad,fecha_registro,fecha_actualizacion)
            VALUES(v_uid,v_categoria_transporte,'medio',0,v_medio,TIMESTAMP '2026-04-01',TIMESTAMP '2026-04-01');
CONTINUE;
END IF;
INSERT INTO habitos(usuario_id,categoria_id,nombre,valor,unidad,fecha_registro,fecha_actualizacion)
VALUES
    (v_uid,v_categoria_transporte,'medio',0,v_medio,TIMESTAMP '2026-04-01',TIMESTAMP '2026-04-01'),
    (v_uid,v_categoria_transporte,'kmSemana',v_km,'km/semana',TIMESTAMP '2026-04-01',TIMESTAMP '2026-04-01'),
    (v_uid,v_categoria_transporte,'diasSemana',2+v_n%5,'dias/semana',TIMESTAMP '2026-04-01',TIMESTAMP '2026-04-01'),
    (v_uid,v_categoria_energia,'vivienda',0,v_vivienda,TIMESTAMP '2026-04-01',TIMESTAMP '2026-04-01'),
    (v_uid,v_categoria_energia,'personas',v_personas,'personas',TIMESTAMP '2026-04-01',TIMESTAMP '2026-04-01'),
    (v_uid,v_categoria_energia,'fuente',0,v_fuente,TIMESTAMP '2026-04-01',TIMESTAMP '2026-04-01'),
    (v_uid,v_categoria_alimentacion,'tipo',0,v_dieta,TIMESTAMP '2026-04-01',TIMESTAMP '2026-04-01'),
    (v_uid,v_categoria_residuos,'plasticos',0,v_plasticos,TIMESTAMP '2026-04-01',TIMESTAMP '2026-04-01'),
    (v_uid,v_categoria_residuos,'reciclas',v_recicla,'boolean',TIMESTAMP '2026-04-01',TIMESTAMP '2026-04-01');
IF v_fuente='Electricidad' THEN
            INSERT INTO habitos(usuario_id,categoria_id,nombre,valor,unidad,fecha_registro,fecha_actualizacion)
            VALUES(v_uid,v_categoria_energia,'consumoKwhDiario',v_kwh,'kwh/dia',TIMESTAMP '2026-04-01',TIMESTAMP '2026-04-01');
END IF;

        -- Tres huellas semanales sintéticas compatibles por miembro; primera y última
        -- disminuyen en institución 1, aumentan en institución 2 y varían en la 3.
FOR v_j IN 1..3 LOOP
            v_km_historico := v_km * CASE
                WHEN v_j=1 AND v_n<=10 THEN 1.30
                WHEN v_j=1 AND v_n<=20 THEN 0.70
                WHEN v_j=1 AND v_n%2=0 THEN 1.10
                WHEN v_j=1 THEN 0.90
                WHEN v_j=2 THEN 1.05 ELSE 1 END;
            v_factor_medio := CASE v_medio WHEN 'Auto' THEN 0.12 WHEN 'Bus' THEN 0.05 WHEN 'Moto' THEN 0.08 ELSE 0 END;
            v_factor_vivienda := CASE v_vivienda WHEN 'Casa' THEN 1.2 ELSE 0.8 END;
            v_factor_fuente := CASE v_fuente WHEN 'Gas' THEN 0.85 WHEN 'Solar' THEN 0.25 ELSE 1 END;
            v_transporte := round(v_km_historico*v_factor_medio,2);
            v_energia := CASE WHEN v_fuente='Electricidad' THEN round(v_kwh*7*0.23825,2)
                            ELSE round(v_factor_vivienda*v_factor_fuente*(1+(v_personas-1)*0.25),2) END;
            v_alimentacion := round((CASE v_dieta WHEN 'Vegana' THEN 0.3 WHEN 'Vegetariana' THEN 0.5 ELSE 1 END)*2,2);
            v_residuos := round((CASE v_plasticos WHEN 'Bajo' THEN 0.2 WHEN 'Medio' THEN 0.5 ELSE 0.9 END)
                              *(CASE WHEN v_recicla=1 THEN 0.7 ELSE 1 END)*2,2);
INSERT INTO huellas_carbono(usuario_id,fecha_calculo,co2_transporte,co2_energia,
                            co2_alimentacion,co2_residuos,co2_total,
                            metodologia_version,periodo_calculo,unidad_calculo,perimetro_calculo,factores_aplicados)
VALUES(v_uid,CASE v_j WHEN 1 THEN TIMESTAMP '2026-05-01 12:00:00'
                      WHEN 2 THEN TIMESTAMP '2026-08-01 12:00:00'
                      ELSE TIMESTAMP '2026-11-20 12:00:00' END,
       v_transporte,v_energia,v_alimentacion,v_residuos,v_transporte+v_energia+v_alimentacion+v_residuos,
       'HUELLAGO_SEMANAL_V1','semanal','kg CO2e','PERSONAL_Y_HOGAR',v_factores);
END LOOP;
END LOOP;

    -- Cuatro recomendaciones de preparación determinista/histórica. No son salidas de Qwen3.
    -- La asociación no lleva metadatos de Ollama ni identidades editoriales fabricadas.
FOR v_j IN 1..4 LOOP
        INSERT INTO recomendaciones_ia AS nueva_recomendacion(titulo,descripcion,prioridad,puntos_recompensa,categoria_id,accion_id,version_accion)
        VALUES ((ARRAY['HG Integral: organiza tus desplazamientos','HG Integral: revisa el consumo del hogar',
                       'HG Integral: planifica tu alimentación','HG Integral: separa tus residuos'])[v_j],
                (ARRAY['Revisa tus trayectos habituales y planifica alternativas aplicables.',
                       'Consulta el consumo eléctrico del hogar y detecta usos prescindibles.',
                       'Planifica comidas con los datos de alimentación que registraste.',
                       'Organiza la separación de residuos según tus hábitos registrados.'])[v_j],
                CASE v_j WHEN 1 THEN 'ALTA' WHEN 2 THEN 'MEDIA' ELSE 'BAJA' END,
                0,(ARRAY[v_categoria_transporte,v_categoria_energia,v_categoria_alimentacion,v_categoria_residuos])[v_j],
                NULL,NULL)
        RETURNING nueva_recomendacion.id INTO v_recomendacion_id;
        v_ids_recomendacion := array_append(v_ids_recomendacion,v_recomendacion_id);
END LOOP;
FOR v_n IN 1..18 LOOP
        INSERT INTO usuarios_recomendaciones_ia AS nueva_asociacion(usuario_id,recomendacion_ia_id,estado,fecha_generacion,fecha_completado)
        VALUES(v_ids_usuario[v_n],v_ids_recomendacion[(v_n-1)%4+1],
               CASE WHEN v_n<=4 THEN 'completado' ELSE 'Pendiente' END,
               TIMESTAMP '2026-11-21 10:00:00'+v_n*INTERVAL '1 minute',
               CASE WHEN v_n<=4 THEN TIMESTAMP '2026-11-22 10:00:00'+v_n*INTERVAL '1 minute' ELSE NULL END)
        RETURNING nueva_asociacion.id INTO v_urid;
        v_ids_asociacion := array_append(v_ids_asociacion,v_urid);
END LOOP;

    -- Retos individuales: diario, semanal, disponible futuro y vencido.
INSERT INTO retos AS nuevo_reto(titulo,descripcion,dificultad,puntos_recompensa,fecha_inicio,fecha_fin,activo,tipo,categoria_id)
VALUES('HG Integral: reto diario de transporte','Registra una alternativa de transporte hoy.','Fácil',25,CURRENT_DATE,CURRENT_DATE,true,'INDIVIDUAL',v_categoria_transporte)
    RETURNING nuevo_reto.id INTO v_rid;
INSERT INTO usuarios_retos(usuario_id,reto_id,estado,progreso,fecha_aceptacion,fecha_completado)
VALUES(v_ids_usuario[1],v_rid,'activo',100,now()-INTERVAL '1 hour',NULL);
INSERT INTO retos AS nuevo_reto(titulo,descripcion,dificultad,puntos_recompensa,fecha_inicio,fecha_fin,activo,tipo,categoria_id)
VALUES('HG Integral: reto semanal de energía','Revisa los hábitos de consumo eléctrico del hogar esta semana.','Media',20,
    CURRENT_DATE-2,CURRENT_DATE+4,true,'INDIVIDUAL',v_categoria_energia)
    RETURNING nuevo_reto.id INTO v_rid;
INSERT INTO usuarios_retos(usuario_id,reto_id,estado,progreso,fecha_aceptacion,fecha_completado)
VALUES(v_ids_usuario[2],v_rid,'completado',100,now()-INTERVAL '3 days',now()-INTERVAL '1 day');
INSERT INTO retos(titulo,descripcion,dificultad,puntos_recompensa,fecha_inicio,fecha_fin,activo,tipo,categoria_id)
VALUES('HG Integral: reto futuro de residuos','Prepara la separación de residuos de la próxima semana.','Fácil',10,
       CURRENT_DATE+7,CURRENT_DATE+14,true,'INDIVIDUAL',v_categoria_residuos);
INSERT INTO retos(titulo,descripcion,dificultad,puntos_recompensa,fecha_inicio,fecha_fin,activo,tipo,categoria_id)
VALUES('HG Integral: reto vencido de alimentación','Actividad sintética cerrada del mes anterior.','Media',10,
       CURRENT_DATE-30,CURRENT_DATE-23,false,'INDIVIDUAL',v_categoria_alimentacion);

-- Dos conversiones históricas sintéticas desde asociaciones propias, sin tocar otras.
FOR v_j IN 1..2 LOOP
        v_n := v_j+4;
INSERT INTO retos AS nuevo_reto(titulo,descripcion,dificultad,puntos_recompensa,fecha_inicio,fecha_fin,activo,tipo,categoria_id,usuario_recomendacion_ia_id)
SELECT 'HG Integral: reto personalizado '||v_j,r.descripcion,'Media',0,CURRENT_DATE,CURRENT_DATE+7,true,
       'INDIVIDUAL',r.categoria_id,v_ids_asociacion[v_n]
FROM recomendaciones_ia r WHERE r.id=v_ids_recomendacion[(v_n-1)%4+1]
    RETURNING nuevo_reto.id INTO v_rid;
INSERT INTO usuarios_retos(usuario_id,reto_id,estado,progreso,fecha_aceptacion,fecha_completado)
VALUES(v_ids_usuario[v_n],v_rid,'activo',v_j*25,now()-INTERVAL '2 hours',NULL);
END LOOP;

    -- Campañas por institución: finalizada, activa y futura.
FOR v_j IN 1..3 LOOP
        FOR v_k IN 1..3 LOOP
            v_nombre_reto := 'HG Integral: campaña '||v_j||'-'||v_k;
INSERT INTO retos AS nuevo_reto(titulo,descripcion,dificultad,puntos_recompensa,fecha_inicio,fecha_fin,
                              activo,tipo,categoria_id,institucion_id)
VALUES(v_nombre_reto,'Campaña colectiva ficticia de la institución '||v_j||'.',
    'Media',0,
    CASE v_k WHEN 1 THEN CURRENT_DATE-45 WHEN 2 THEN CURRENT_DATE-5 ELSE CURRENT_DATE+10 END,
    CASE v_k WHEN 1 THEN CURRENT_DATE-15 WHEN 2 THEN CURRENT_DATE+10 ELSE CURRENT_DATE+30 END,
    v_k<>1,'COLECTIVO',v_categoria_residuos,v_ids_institucion[v_j])
    RETURNING nuevo_reto.id INTO v_rid;
v_ids_campana := array_append(v_ids_campana,v_rid);
            IF v_k<=2 THEN
                FOR v_n IN ((v_j-1)*10+1)..((v_j-1)*10+3) LOOP
                    INSERT INTO usuarios_retos(usuario_id,reto_id,estado,progreso,fecha_aceptacion,fecha_completado)
                    VALUES(v_ids_usuario[v_n],v_rid,
                           CASE WHEN v_k=1 THEN 'completado' ELSE 'activo' END,
                           CASE WHEN v_k=1 THEN 100 ELSE (v_n%3+1)*20 END,
                           CASE WHEN v_k=1 THEN now()-INTERVAL '40 days' ELSE now()-INTERVAL '4 days' END,
                           CASE WHEN v_k=1 THEN now()-INTERVAL '20 days' ELSE NULL END);
END LOOP;
END IF;
            IF v_k=1 THEN
                INSERT INTO resultados_retos_colectivos(reto_id,estado,fecha_cierre,participantes,progreso_final)
                VALUES(v_rid,'EXITOSO',now()-INTERVAL '15 days',3,100);
END IF;
END LOOP;
END LOOP;

    -- Insignias acumuladas coherentes con eco puntos y con un reto completado.
INSERT INTO usuarios_insignias(usuario_id,insignia_id,fecha_obtencion)
SELECT u.id,i.id,TIMESTAMP '2026-11-23 12:00:00'
FROM usuarios u JOIN insignias i ON i.puntos_requeridos IS NOT NULL
WHERE u.correo LIKE 'hg.integral.%@example.invalid' AND u.eco_puntos>=i.puntos_requeridos
  AND i.nombre IN ('Primer paso verde','Eco aprendiz','Guardián verde','Héroe ecológico','Maestro sostenible');
INSERT INTO usuarios_insignias(usuario_id,insignia_id,fecha_obtencion)
SELECT v_ids_usuario[2],i.id,TIMESTAMP '2026-11-24 12:00:00'
FROM insignias i WHERE i.nombre='Reto de energía completado';

-- Eventos internos de prueba solo para usuarios que conservan la preferencia activa.
INSERT INTO notificaciones(usuario_id,titulo,mensaje,tipo,leida,fecha_creacion,clave_evento)
SELECT ur.usuario_id,'Reto completado','Completaste un reto de prueba integral.',
       'RETO_COMPLETADO',false,ur.fecha_completado,'RETO_COMPLETADO:'||ur.id
FROM usuarios_retos ur JOIN usuarios u ON u.id=ur.usuario_id
                       JOIN retos r ON r.id=ur.reto_id
WHERE u.correo LIKE 'hg.integral.%@example.invalid' AND u.notificaciones_activas
  AND ur.estado='completado' AND r.institucion_id IS NULL;
INSERT INTO notificaciones(usuario_id,titulo,mensaje,tipo,leida,fecha_creacion,clave_evento)
SELECT ui.usuario_id,'Insignia obtenida','Obtuviste una insignia de prueba integral.',
       'INSIGNIA',ui.id%2=0,ui.fecha_obtencion,'INSIGNIA:'||ui.insignia_id
FROM usuarios_insignias ui JOIN usuarios u ON u.id=ui.usuario_id
WHERE u.correo LIKE 'hg.integral.%@example.invalid' AND u.notificaciones_activas;
INSERT INTO notificaciones(usuario_id,titulo,mensaje,tipo,leida,fecha_creacion,clave_evento)
SELECT u.id,'Nuevo nivel','Alcanzaste el nivel '||u.nivel||' en este escenario sintético.',
       'NIVEL',true,TIMESTAMP '2026-11-23 12:00:00','NIVEL_ALCANZADO:'||u.nivel
FROM usuarios u WHERE u.correo LIKE 'hg.integral.%@example.invalid'
                  AND u.notificaciones_activas AND u.nivel>1;

-- Publicaciones con único origen permitido: insignia o participación propia.
INSERT INTO publicaciones_comunitarias(autor_id,insignia_id,usuario_reto_id,titulo,fecha_publicacion)
SELECT ui.usuario_id,ui.insignia_id,NULL,'HG Integral: compartí una insignia '||ui.insignia_id,
       TIMESTAMP '2026-11-24 15:00:00'
FROM usuarios_insignias ui JOIN usuarios u ON u.id=ui.usuario_id
WHERE u.id IN (v_ids_usuario[1],v_ids_usuario[2])
  AND ui.insignia_id=(SELECT i.id FROM insignias i WHERE i.nombre='Primer paso verde');
INSERT INTO publicaciones_comunitarias(autor_id,insignia_id,usuario_reto_id,titulo,fecha_publicacion)
SELECT ur.usuario_id,NULL,ur.id,'HG Integral: compartí un reto completado',
       TIMESTAMP '2026-11-24 15:15:00'
FROM usuarios_retos ur JOIN usuarios u ON u.id=ur.usuario_id
                       JOIN retos r ON r.id=ur.reto_id
WHERE u.id=v_ids_usuario[2] AND ur.estado='completado' AND r.institucion_id IS NULL;

-- Aserciones finales: ante una anomalía, PostgreSQL revierte todo el bloque.
IF (SELECT count(*) FROM usuarios u WHERE u.correo LIKE 'hg.integral.%@example.invalid')<>30
       OR (SELECT count(*) FROM instituciones i WHERE i.identificador_fiscal LIKE 'HG-INTEGRAL-%')<>3
       OR (SELECT count(*) FROM grupos_institucionales g WHERE g.nombre LIKE 'HG Integral %')<>6
       OR (SELECT count(*) FROM usuarios_instituciones ui JOIN usuarios u ON u.id=ui.usuario_id WHERE u.correo LIKE 'hg.integral.%@example.invalid')<>27
       OR (SELECT count(*) FROM huellas_carbono h JOIN usuarios u ON u.id=h.usuario_id WHERE u.correo LIKE 'hg.integral.%@example.invalid')<>81
       OR (SELECT count(*) FROM recomendaciones_ia r WHERE r.titulo LIKE 'HG Integral: %')<>4
       OR (SELECT count(*) FROM usuarios_recomendaciones_ia ur JOIN usuarios u ON u.id=ur.usuario_id WHERE u.correo LIKE 'hg.integral.%@example.invalid')<>18
       OR (SELECT count(*) FROM retos r WHERE r.titulo LIKE 'HG Integral: %')<>15
       OR (SELECT count(*) FROM resultados_retos_colectivos rc JOIN retos r ON r.id=rc.reto_id WHERE r.titulo LIKE 'HG Integral: %')<>3
       OR EXISTS (SELECT 1 FROM usuarios u WHERE u.correo LIKE 'hg.integral.%@example.invalid' AND u.nivel<>u.eco_puntos/100+1)
       OR EXISTS (SELECT 1 FROM huellas_carbono h JOIN usuarios u ON u.id=h.usuario_id WHERE u.correo LIKE 'hg.integral.%@example.invalid' AND h.co2_total<>h.co2_transporte+h.co2_energia+h.co2_alimentacion+h.co2_residuos)
       OR EXISTS (SELECT 1 FROM usuarios_instituciones ui JOIN grupos_institucionales g ON g.id=ui.grupo_id JOIN usuarios u ON u.id=ui.usuario_id WHERE u.correo LIKE 'hg.integral.%@example.invalid' AND g.institucion_id<>ui.institucion_id)
    THEN
        RAISE EXCEPTION 'Verificación integral fallida: toda la transacción será revertida';
END IF;
    RAISE NOTICE 'HuellaGo integral: 30 usuarios, 3 instituciones, 6 grupos, 27 afiliaciones, 81 huellas, 4 canónicas, 18 asociaciones, 15 retos y 3 resultados colectivos preparados';
END
$huellago$;

-- Usuarios ficticios para probar los rankings. Esta sección solo corre cuando
-- HUELLAGO_DB_LOAD_DEMO_DATA=true; conserva los registros existentes y no
-- toca puntos ni afiliaciones de cuentas reales.
DO $ranking_demo$
DECLARE
    v_num integer;
    v_email text;
    v_user_id bigint;
    v_institution_id bigint;
    v_institution_name text;
    v_institution_sigla text;
    v_points integer;
    v_count integer;
    v_password_hash constant text := '$2a$10$RWKOCtMU/y8z8jEF6TaLAORj.OW77tfhdroZEYeV/62tSC.tTNsN.';
    v_full_name text;
    v_demo_names constant text[] := ARRAY[
        'Alejandro Quispe','Mariana Flores','Rodrigo Chávez','Fernanda Ríos','Luis Mendoza',
        'Sofía Gutiérrez','Nicolás Paredes','Valentina Herrera','Camila Rojas','Mateo Salazar',
        'Daniela Vargas','Sebastián Castro','Lucía Medina','Gabriel Torres','Emilia Navarro',
        'Joaquín Cárdenas','Micaela Reyes','Diego Morales','Paula Campos','Martín Espinoza',
        'Andrea Castillo','Thiago Ponce','Renata Aguilar','Felipe Cabrera','Gabriela Fuentes',
        'Adrián Valdez','Julieta Peña','Samuel Lozano','Ximena Flores','Bruno Silva',
        'Catalina León','Rafael Soto','Natalia Ibarra','Álvaro Núñez','Isabella Vega',
        'Tomás Villanueva','Elena Carrasco','Benjamín Chávez','Aitana Tapia','Esteban Rivas',
        'Carla Palacios','Matías Córdova','Abril Mendoza','Santiago Acosta','Ana Beltrán',
        'Leonardo Cáceres','Claudia Hurtado','Franco Peralta','Zoe Escalante','Cristian Valdivia',
        'Fiorella Bustamante','Marco Zamora','Melissa Barrientos','Eduardo Arce','Pilar Noriega',
        'Andrés Salinas','Kiara Pacheco','Jaime Paredes','Ariana Delgado','César Alfaro',
        'Milagros Cueva','Iván Lazo','Noelia Vera','Gonzalo Carpio','Teresa Ugarte',
        'Bruno Tello','Marisol Neyra','Raúl Meza','Patricia Huamán','Hugo Salcedo'
    ];
BEGIN
    IF current_setting('huellago.db.load_demo_data', true) IS DISTINCT FROM 'true' THEN
        RETURN;
    END IF;
    IF current_database() NOT IN ('huellagodb', 'huellagodb_hu29_test') THEN
        RAISE EXCEPTION 'Destino no autorizado para usuarios demo de ranking: %', current_database();
    END IF;
    PERFORM pg_advisory_xact_lock(hashtext('HuellaGo_Ranking_Demo_Users_v1'));

    -- Los 30 usuarios HG Integral son fixtures conocidos por su correo reservado.
    -- Solo se actualizan sus campos de nombre; puntos y relaciones quedan intactos.
    FOR v_num IN 1..30 LOOP
        v_full_name := v_demo_names[v_num];
        UPDATE usuarios SET nombres=split_part(v_full_name,' ',1), apellidos=split_part(v_full_name,' ',2)
        WHERE lower(correo)='hg.integral.'||lpad(v_num::text,2,'0')||'@example.invalid';
    END LOOP;

    FOR v_num IN 1..70 LOOP
        v_email := 'hg.ranking.demo.' || lpad(v_num::text, 3, '0') || '@example.invalid';
        v_full_name := v_demo_names[v_num];
        v_institution_sigla := CASE
            WHEN v_num <= 15 THEN 'UPC'
            WHEN v_num <= 27 THEN 'PUCP'
            WHEN v_num <= 45 THEN 'UNMSM'
            WHEN v_num <= 55 THEN 'ULIMA'
            ELSE 'UNI'
        END;
        v_institution_name := CASE v_institution_sigla
            WHEN 'UPC' THEN 'Universidad Peruana de Ciencias Aplicadas'
            WHEN 'PUCP' THEN 'Pontificia Universidad Católica del Perú'
            WHEN 'UNMSM' THEN 'Universidad Nacional Mayor de San Marcos'
            WHEN 'ULIMA' THEN 'Universidad de Lima'
            ELSE 'Universidad Nacional de Ingeniería'
        END;
        v_points := 50 + (v_num * 37);

        SELECT id INTO v_institution_id FROM instituciones
        WHERE tipo='UNIVERSIDAD' AND pais='PE' AND siglas=v_institution_sigla
        ORDER BY id LIMIT 1;
        IF v_institution_id IS NULL THEN
            RAISE EXCEPTION 'Falta la universidad inicial % (%)', v_institution_name, v_institution_sigla;
        END IF;

        INSERT INTO usuarios(nombres,apellidos,correo,contrasena,correo_verificado,eco_puntos,nivel,
                             notificaciones_activas,visibilidad_comunidad,tema_preferido,unidades_preferidas,
                             fecha_creacion,fecha_actualizacion)
        SELECT split_part(v_full_name,' ',1), split_part(v_full_name,' ',2),
               v_email, v_password_hash, true, v_points, (v_points / 100) + 1,
               false, true, 'claro', 'metric', now(), now()
        WHERE NOT EXISTS (SELECT 1 FROM usuarios WHERE lower(correo)=lower(v_email));

        SELECT id INTO v_user_id FROM usuarios WHERE lower(correo)=lower(v_email);
        IF v_user_id IS NULL THEN
            RAISE EXCEPTION 'No se pudo resolver la cuenta demo %', v_email;
        END IF;

        UPDATE usuarios SET nombres=split_part(v_full_name,' ',1), apellidos=split_part(v_full_name,' ',2)
        WHERE id=v_user_id;

        -- Solo repara vínculos de las cuentas con marcador demo reservado;
        -- usuarios y afiliaciones reales no se consultan para ser modificados.
        UPDATE usuarios_instituciones SET estado='INACTIVA'
        WHERE usuario_id=v_user_id AND estado='ACTIVA' AND institucion_id<>v_institution_id
          AND EXISTS (SELECT 1 FROM usuarios WHERE id=v_user_id AND correo LIKE 'hg.ranking.demo.%@example.invalid');
        UPDATE usuarios_instituciones SET estado='ACTIVA', rol='MIEMBRO', grupo_id=NULL
        WHERE usuario_id=v_user_id AND institucion_id=v_institution_id;
        GET DIAGNOSTICS v_count = ROW_COUNT;
        IF v_count=0 THEN
            INSERT INTO usuarios_instituciones(usuario_id,institucion_id,rol,grupo_id,fecha_afiliacion,estado)
            SELECT v_user_id,v_institution_id,'MIEMBRO',NULL,now(),'ACTIVA'
            WHERE NOT EXISTS (SELECT 1 FROM usuarios_instituciones
                              WHERE usuario_id=v_user_id AND institucion_id=v_institution_id);
        END IF;
    END LOOP;

    IF (SELECT count(*) FROM usuarios WHERE correo LIKE 'hg.ranking.demo.%@example.invalid') <> 70
       OR (SELECT count(*) FROM usuarios_instituciones ui JOIN usuarios u ON u.id=ui.usuario_id
           WHERE u.correo LIKE 'hg.ranking.demo.%@example.invalid' AND ui.estado='ACTIVA') <> 70 THEN
        RAISE EXCEPTION 'El conjunto demo del ranking está incompleto o tiene afiliaciones activas duplicadas';
    END IF;
END
$ranking_demo$;

-- Consulta informativa dentro de la misma transacción; el COMMIT solo se alcanza
-- si el bloque anterior y todas sus aserciones terminaron sin error.
SELECT 'usuarios' AS tabla,count(*) AS registros FROM usuarios u WHERE u.correo LIKE 'hg.integral.%@example.invalid'
UNION ALL SELECT 'instituciones',count(*) FROM instituciones i WHERE i.identificador_fiscal LIKE 'HG-INTEGRAL-%'
UNION ALL SELECT 'grupos_institucionales',count(*) FROM grupos_institucionales g WHERE g.nombre LIKE 'HG Integral %'
UNION ALL SELECT 'habitos',count(*) FROM habitos h JOIN usuarios u ON u.id=h.usuario_id WHERE u.correo LIKE 'hg.integral.%@example.invalid'
UNION ALL SELECT 'huellas_carbono',count(*) FROM huellas_carbono h JOIN usuarios u ON u.id=h.usuario_id WHERE u.correo LIKE 'hg.integral.%@example.invalid'
UNION ALL SELECT 'retos',count(*) FROM retos r WHERE r.titulo LIKE 'HG Integral: %'
UNION ALL SELECT 'usuarios_retos',count(*) FROM usuarios_retos ur JOIN usuarios u ON u.id=ur.usuario_id WHERE u.correo LIKE 'hg.integral.%@example.invalid'
UNION ALL SELECT 'recomendaciones_ia',count(*) FROM recomendaciones_ia r WHERE r.titulo LIKE 'HG Integral: %'
UNION ALL SELECT 'usuarios_recomendaciones_ia',count(*) FROM usuarios_recomendaciones_ia ur JOIN usuarios u ON u.id=ur.usuario_id WHERE u.correo LIKE 'hg.integral.%@example.invalid'
UNION ALL SELECT 'notificaciones',count(*) FROM notificaciones nt JOIN usuarios u ON u.id=nt.usuario_id WHERE u.correo LIKE 'hg.integral.%@example.invalid'
UNION ALL SELECT 'publicaciones_comunitarias',count(*) FROM publicaciones_comunitarias p WHERE p.titulo LIKE 'HG Integral: %'
UNION ALL SELECT 'usuarios_insignias',count(*) FROM usuarios_insignias ui JOIN usuarios u ON u.id=ui.usuario_id WHERE u.correo LIKE 'hg.integral.%@example.invalid'
UNION ALL SELECT 'usuarios_objetivos_ambientales',count(*) FROM usuarios_objetivos_ambientales x JOIN usuarios u ON u.id=x.usuario_id WHERE u.correo LIKE 'hg.integral.%@example.invalid'
UNION ALL SELECT 'resultados_retos_colectivos',count(*) FROM resultados_retos_colectivos x JOIN retos r ON r.id=x.reto_id WHERE r.titulo LIKE 'HG Integral: %'
UNION ALL SELECT 'usuarios_instituciones',count(*) FROM usuarios_instituciones ui JOIN usuarios u ON u.id=ui.usuario_id WHERE u.correo LIKE 'hg.integral.%@example.invalid'
ORDER BY tabla;
COMMIT;
