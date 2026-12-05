# HuellaGo Backend

API REST académica para registrar hábitos, calcular huella de carbono y acompañar acciones ambientales con retos, EcoPuntos, insignias, rankings, instituciones y recomendaciones.

## Tecnologías

Java 21, Spring Boot 4.1.1, Spring Security/JWT, Spring Data JPA, PostgreSQL, Maven, OpenAPI, PDFBox y Ollama para recomendaciones.

## Requisitos y ejecución local

- JDK 21 y PostgreSQL 18, local o en Docker.
- Maven Wrapper incluido: `./mvnw` (macOS/Linux) o `mvnw.cmd` (Windows).
- Ollama es opcional; se necesita para generar recomendaciones con `qwen3:4b-instruct`.

Crea la base `huellagodb` y un rol PostgreSQL con permisos sobre ella. Copia los valores pertinentes de `.env.example` a la configuración de entorno de IntelliJ (**Run > Edit Configurations > Environment variables**); Spring Boot no carga `.env` automáticamente. Ejecuta `./mvnw spring-boot:run` o inicia `HuellaGoBackendApplication`. El servidor usa por defecto `127.0.0.1:8081`. Swagger está disponible en `http://localhost:8081/swagger-ui/index.html` si se habilita.

La clave JWT local se crea y conserva en `~/.huellago/jwt-secret`. No la copies al repositorio.

## PostgreSQL e inicialización

Hibernate usa `ddl-auto=update`. Después, `PostgresProjectInitializer` ejecuta `src/main/resources/data.sql` dentro de una transacción al iniciar la aplicación. El archivo contiene catálogos y datos sintéticos opcionales; los bloques de demostración dependen de `HUELLAGO_DB_LOAD_DEMO_DATA`. El inicializador puede volver a ejecutarlo en cada reinicio. No habilites datos sintéticos en producción; conserva un respaldo de las bases existentes. No ejecutes el archivo manualmente.

`docker-compose.yml` ofrece PostgreSQL aislado en `127.0.0.1:55432` y Ollama opcional en `127.0.0.1:11435`. La base Compose es `huellagodb_hu29_test`; la URL y contraseña deben coincidir con el entorno del backend. Para iniciar solo PostgreSQL: `docker compose up -d postgres`. Los volúmenes conservan datos; evita `docker compose down -v` si deseas mantenerlos.

## Variables de entorno

Consulta `.env.example`. Las principales:

| Variable | Uso |
| --- | --- |
| `HUELLAGO_DB_URL`, `HUELLAGO_DB_USERNAME`, `HUELLAGO_DB_PASSWORD` | Conexión PostgreSQL. |
| `HUELLAGO_JWT_SECRET` | Firma JWT estable y segura en AWS; localmente se crea una clave persistente. |
| `HUELLAGO_CORS_ALLOWED_ORIGINS` | Orígenes autorizados del frontend; en AWS usa dominios HTTPS exactos. |
| `HUELLAGO_SERVER_PORT`, `HUELLAGO_SERVER_ADDRESS` | Puerto y dirección del servidor. |
| `HUELLAGO_SMTP_HOST`, `HUELLAGO_SMTP_PORT`, `HUELLAGO_SMTP_USERNAME`, `HUELLAGO_SMTP_PASSWORD`, `HUELLAGO_SMTP_FROM` | SMTP para verificación y recuperación. |
| `HUELLAGO_EMAIL_VERIFICATION_ENABLED`, `HUELLAGO_RECOVERY_ENABLED` | Activación de correo de verificación y recuperación. |
| `HUELLAGO_OLLAMA_ENABLED`, `HUELLAGO_OLLAMA_BASE_URL` | Proveedor de recomendaciones IA. |
| `HUELLAGO_GEOAPIFY_ENABLED`, `HUELLAGO_GEOAPIFY_API_KEY` | Búsqueda opcional de puntos sostenibles. |

No guardes secretos reales en archivos versionados. Para Gmail usa una contraseña de aplicación, SMTP autenticado y STARTTLS. Los códigos de verificación vencen en 10 minutos y los de recuperación en 15 minutos.

## Preparación para AWS

Toda la configuración de Spring reside en `application.properties` y se personaliza mediante variables de entorno; no hay perfiles de configuración separados.

1. Usa RDS for PostgreSQL con conectividad privada, TLS, respaldos y rol de mínimo privilegio.
2. Guarda credenciales en AWS Secrets Manager o Parameter Store. Configura `HUELLAGO_DB_*`, `HUELLAGO_JWT_SECRET` y `HUELLAGO_SMTP_*`.
3. Establece `HUELLAGO_CORS_ALLOWED_ORIGINS` con el origen HTTPS del frontend, `HUELLAGO_SERVER_ADDRESS=0.0.0.0`, el puerto asignado y `HUELLAGO_DB_LOAD_DEMO_DATA=false`.
4. Deshabilita Swagger en producción (`HUELLAGO_SWAGGER_ENABLED=false`) y sirve tráfico mediante HTTPS.
5. Empaqueta con `./mvnw clean package -DskipTests` y ejecuta `target/huellago-backend-0.0.1-SNAPSHOT.jar` en ECS, App Runner u otro servicio Java administrado.
6. Valida en staging conexión a RDS, CORS, autenticación y correo antes de abrir el servicio.

El frontend debe apuntar al backend público o usar rutas relativas detrás del mismo dominio. No se ha realizado un despliegue AWS.

## Integraciones y estructura

Open-Meteo proporciona información orientativa de calidad del aire. Geoapify es opcional y requiere clave. Ollama puede ejecutarse localmente o con el perfil `ia` de Docker Compose. `recomendaciones_en_US.properties` contiene traducciones de contenido dinámico generado por el backend.

`controllers` expone la API; `services` y `serviceimpl` contienen la lógica; `entities` y `repositories` modelan PostgreSQL; `dtos` define contratos HTTP; `security` gestiona JWT y permisos. Se conservan los Resource Bundles usados para respuestas del backend y correos.

## Equipo

HuellaGo - Grupo 5, Universidad Peruana de Ciencias Aplicadas (UPC). Trabajo académico de Arquitectura de Aplicaciones Web.
