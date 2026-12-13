# KromaTV

Reproductor IPTV + VOD (Películas y Series) multiplataforma en Flutter (`media_kit` / `libmpv`) diseñado para **Windows Desktop** y **Amazon Fire TV / Android TV**.

## Características principales

- **TV en directo estilo TiviMate:** Guía EPG vertical por franjas horarias, categorías rápidas, favoritos, zapping instantáneo y soporte para listas M3U / Xtream Codes y XMLTV `.xml.gz`.
- **Catálogo VOD de Películas y Series:** Estanterías cinemáticas, clasificación por plataforma/género, historial *Continuar viendo* con reanudación precisa y navegación completa con mando D-Pad o teclado.
- **Motor de vídeo adaptado al hardware:**
  - **Windows Desktop:** Pipeline de mejora GPU neuronal con shaders GLSL (`FSRCNNX`, `CfL`, `SSimSuperRes`, `AMD CAS`, `Color+Vibrance`).
  - **Fire TV / Android TV:** Ruta hardware directa sin shaders (`hwdec=mediacodec,auto-safe`, `gpu-dumb-mode=yes`, `profile=fast`) más opción de motor *Ultra Fluido* (`vo=mediacodec_embed`) en ⚙️.
- **Audio y subtítulos por defecto:** Preferencia automática de audio en Español (España / Castellano) con subtítulos desactivados salvo selección manual.
- **Auto-actualización OTA:** Comprobación automática frente a GitHub Releases y descarga/instalación directa desde la app tanto en Fire TV (elige automáticamente `armeabi-v7a` o `arm64-v8a`) como en Windows.

## Publicar una nueva versión (OTA automático)

1. Actualiza `version:` en `pubspec.yaml` y `defaultValue` en `lib/core/constants/app_constants.dart`.
2. Haz commit de tus cambios en `main`.
3. Crea y sube un tag semántico:
   ```bash
   git tag v1.0.1
   git push origin main --tags
   ```
4. GitHub Actions (`.github/workflows/release.yml`) compilará automáticamente los APKs firmados (`armeabi-v7a` y `arm64-v8a`) y el ZIP de Windows x64, publicándolos como GitHub Release. KromaTV avisará automáticamente a tus dispositivos para actualizar.

## Privacidad y seguridad

- Este repositorio **solo contiene código fuente**. Las listas IPTV, credenciales Xtream, bases de datos locales y claves de firma Android (`android/key.properties`, `*.jks`) están excluidas en `.gitignore`.
