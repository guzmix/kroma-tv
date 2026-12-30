---
name: design-principles
description: Principios duraderos, tradeoffs por defecto e invariantes innegociables para tomar decisiones en KromaTV. Léela antes de proponer arquitectura, UI o fixes.
---

# Principios de diseño — KromaTV

Las reglas mecánicas viven en tests, `analysis_options.yaml` y `tool/ui_audit.py`. Este archivo solo fija criterio de decisión.

## Tradeoffs y valores por defecto
1. **Estabilidad de reproducción y zapping antes que adornos:** si una mejora visual penaliza fluidez de `media_kit`, arranque en frío o navegación en Fire TV, se simplifica o se descarta.
2. **Paridad de entrada sin comprometer cada plataforma:** Desktop/TV se gobierna 100% con D-Pad/teclado (`TvFocusable` con foco visible); Android móvil es vertical OLED y pasa a horizontal solo en reproducción a pantalla completa.
3. **Broadcast & Cinema Quiet (`DESIGN.md`):** superficies mate oscuras, texto alabastro cálido, un único acento ámbar (`AppColors.signalAmber`), colores semánticos solo para significado real y cifras tabulares en horas, duraciones y marcadores.
4. **Restar antes de sumar:** prefiere borrar código muerto, duplicado o ramas sin uso antes de añadir abstracciones o nuevos ajustes en pantalla.
5. **Fallos degradan con dignidad:** listas vacías, EPG caída, logos rotos o proveedores lentos muestran estado claro sin `RenderFlex` overflow ni pantallas negras congeladas.

## Invariantes innegociables
- **Privacidad de credenciales:** las contraseñas Xtream y URLs con credenciales se cifran antes de persistirse o sincronizarse; nunca viajan ni se guardan en claro ni se suben al repo.
- **Ruta de vídeo por hardware:** Windows puede usar shaders GLSL; Fire TV y Android usan ruta hardware directa sin shaders pesados.
- **Celdas EPG extremas:** toda celda de guía debe tolerar anchos mínimos (`2px-30px`) sin desbordar layout.
- **Un fallo repetido se vuelve check automático:** si el mismo error ocurre dos veces, se codifica en test o en `tool/ui_audit.py` en vez de añadir otra frase a una skill.
