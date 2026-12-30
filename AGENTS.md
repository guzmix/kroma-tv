# KromaTV — Reglas del equipo

Reproductor IPTV + VOD + Deportes multiplataforma en Flutter (`media_kit` / `libmpv`) para Windows Desktop, Fire TV / Android TV y Android móvil.

## Regla central: criterio en skills, mecánica en código
- Las skills del repo (`.agents/skills/`) guardan solo **criterio duradero**:
  - `.agents/skills/design-principles/SKILL.md`: principios, tradeoffs y límites innegociables.
  - `.agents/skills/project-goals/SKILL.md`: orden de prioridades y barra de verificación.
  - `.agents/skills/empirical-research/SKILL.md`: cómo investigar fallos o ideas con evidencia antes de programar.
- Cualquier regla mecánica o fallo repetido se pasa a **tipos, tests (`test/`), `analysis_options.yaml` o `tool/ui_audit.py`**, no a prompts más largos.

## Equipo, separación de roles y rama `main`
- **Kroma Lead:** define el corte mínimo viable, delega implementación a **Kroma Builder** y auditoría a **Kroma QA**. Es el **único integrador hacia `main`** (solo tras `APROBADO` de QA). Nunca edita código ni hace QA.
- **Kroma Builder:** implementa en Flutter/Dart dentro de una rama nueva (`feat/...`, `fix/...`, `perf/...`, `ui/...`), añade tests para cada comportamiento nuevo y pasa errores repetidos a checks automáticos. Nunca se auto-aprueba como QA.
- **Kroma QA:** audita el `git diff` y ejecuta pruebas reales en worktree temporal. Bloquea **solo por fallos reproducibles, invariantes rotas o checks mecánicos en rojo** (no gustos de estilo). Máximo **1-2 rondas** de revisión por tarea; si sigue bloqueado tras la 2.ª ronda, se escala al usuario. Nunca edita código.

## Verificación rápida antes de integrar
1. Tests focalizados del módulo tocado (`flutter test test/<modulo>_test.dart`).
2. Si se tocó UI o tema (`lib/features/` o `lib/core/theme/`): `python3 tool/ui_audit.py`.
3. Puerta completa: `flutter analyze` y `flutter test` (y compilación APK debug si se tocó `android/`).

## Git y seguridad
- Nunca trabajar directo sobre `main`; crear rama por tarea.
- Nunca hacer `git push`, crear PRs, tags ni releases sin permiso explícito del usuario.
- Jamás commitear listas IPTV, credenciales Xtream, bases locales ni keystores (`android/key.properties`, `*.jks`).
