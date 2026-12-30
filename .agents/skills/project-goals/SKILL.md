---
name: project-goals
description: Orden de prioridades y barra de verificación medible para KromaTV y sus subsistemas. Úsala para priorizar tareas y decidir si un cambio está listo para aprobarse.
---

# Metas y barra de verificación — KromaTV

## Orden de prioridad (en caso de conflicto, gana el número menor)
1. **Reproducción y datos intactos:** TV en directo, VOD (películas/series), addons Stremio, audio/subtítulos, Cast y cifrado de credenciales sin regresiones.
2. **Navegación sin bloqueos ni overflows:** D-Pad/teclado en TV/Desktop, pestañas táctiles en móvil y celdas EPG sin `RenderFlex` overflow.
3. **Fidelidad visual y accesibilidad:** cumplimiento real de `DESIGN.md` (contraste WCAG AA, pesos de fuente empaquetados, cero colores opacos hardcoded fuera de tema).
4. **Fluidez y latencia:** arranque rápido, scroll fluido en listas/EPG y llamadas de red (Deportes/EPG/VOD) cacheadas o cancelables sin bloquear UI.

## Barra de verificación por cambio
- **Rápida (durante desarrollo):** `flutter test <archivo_relevante>` + `python3 tool/ui_audit.py` (si toca `lib/features/` o `lib/core/theme/`).
- **Puerta de QA (obligatoria antes de `APROBADO`):**
  1. `flutter analyze` con 0 errores.
  2. `flutter test` en verde (incluyendo tests nuevos del comportamiento o regresión).
  3. `python3 tool/ui_audit.py` con código de salida 0 cuando haya cambios visuales o de tema.
  4. Si se tocó `android/` o código nativo: compilación local de APK debug (baja RAM) en verde.
- **Criterio de rechazo en QA:** bloquear **solo** por bugs reproducibles, invariantes rotas o checks fallando, con archivo, línea y comando de reproducción. Máximo 1-2 rondas antes de escalar al usuario.
- **Pendiente explícito:** reportar siempre qué parte requiere validación real en Windows (`.exe`) o Fire TV / Android físico.
