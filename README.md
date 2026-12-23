# KromaTV

Reproductor IPTV + VOD (Películas y Series) multiplataforma en Flutter (`media_kit` / `libmpv`) para **Windows Desktop**, **Amazon Fire TV / Android TV** y **Android móvil**. Versión actual: **1.6.0**.

## Características principales

- **TV en directo estilo TiviMate:** Guía EPG vertical por franjas horarias, categorías rápidas, favoritos, zapping instantáneo y soporte para listas M3U / Xtream Codes y XMLTV `.xml.gz`.
- **Catálogo VOD de Películas y Series:** Estanterías cinemáticas, clasificación por plataforma/género, historial *Continuar viendo* con reanudación precisa y navegación completa con mando D-Pad, teclado o gestos táctiles.
- **Android móvil:** Interfaz vertical OLED (`KromaMobileShell`) con pestañas Inicio, Deportes, TV, Películas, Series y Favoritos. El teléfono permanece en portrait al navegar y pasa a landscape inmersivo solo en reproducción a pantalla completa.
- **Deportes:** Hub de jornada con calendario de 7 días. Combina APIs públicas (ESPN: LaLiga, Champions, Europa League, Copa del Rey, Premier, Serie A, Bundesliga, NBA, NFL, F1, ATP, WTA, UFC; EuroLeague v2; Liga Endesa ACB; MotoGP PulseLive) con la EPG/canales IPTV locales. Disponible en desktop/TV y en la pestaña móvil.
- **Google Cast:** En Android, envío de TV en directo y VOD a Chromecast / Google Cast (los `.ts` Xtream se adaptan a HLS `.m3u8`). En Windows solo se muestra la interfaz de vista previa.
- **Cloudflare WARP / WireGuard:** Interruptor VPN de un toque. En Android usa el backend WireGuard embebido (perfil WARP gratuito, split tunnel por app y `.conf` personalizado). En Windows controla `warp-cli.exe` del cliente oficial.
- **Cuenta y sincronización:** Login opcional por Email OTP (Supabase). Sincroniza listas, favoritos, grupos ocultos, recientes, progreso VOD y preferencias de audio/subtítulos entre dispositivos. Las contraseñas Xtream y URLs con credenciales se cifran antes de persistirse o subirse; no viajan en claro.
- **Addons Stremio:** Instalación de addons por URL de manifest para streams y subtítulos de películas, con almacenamiento local de la lista de addons.
- **Motor de vídeo adaptado al hardware:**
  - **Windows Desktop:** Pipeline de mejora GPU neuronal con shaders GLSL (`FSRCNNX`, `CfL`, `SSimSuperRes`, `AMD CAS`, `Color+Vibrance`).
  - **Fire TV / Android TV:** Ruta hardware directa sin shaders (`hwdec=mediacodec,auto-safe`, `gpu-dumb-mode=yes`, `profile=fast`) más opción de motor *Ultra Fluido* (`vo=mediacodec_embed`) en ⚙️.
  - **Android móvil:** Misma ruta hardware Android, UI táctil y Cast.
- **Audio y subtítulos por defecto:** Preferencia automática de audio en Español (España / Castellano) con subtítulos desactivados salvo selección manual.
- **Auto-actualización OTA:** Comprobación automática frente a GitHub Releases (`latest.json`, con fallback a la API de GitHub) y descarga/instalación directa desde la app en Fire TV / Android (`armeabi-v7a` o `arm64-v8a`) y Windows.

## Publicar una nueva versión (OTA automático)

1. Actualiza `version:` en `pubspec.yaml` y `defaultValue` en `lib/core/constants/app_constants.dart`.
2. Haz commit de tus cambios en `main`.
3. Crea y sube un tag semántico:
   ```bash
   git tag v1.6.0
   git push origin main --tags
   ```
4. GitHub Actions (`.github/workflows/release.yml`) compilará automáticamente los APKs firmados (`armeabi-v7a` y `arm64-v8a`) y el ZIP de Windows x64, publicándolos como GitHub Release. KromaTV avisará automáticamente a tus dispositivos para actualizar.

## Privacidad y seguridad

- Este repositorio **solo contiene código fuente**. Las listas IPTV, credenciales Xtream, bases de datos locales y claves de firma Android (`android/key.properties`, `*.jks`) están excluidas en `.gitignore`.
- Las contraseñas Xtream se cifran en SQLite y en el payload de sincronización. Las filas antiguas en claro se migran al abrir la base de datos y se reescriben cifradas en la siguiente subida a la nube.
