---
name: empirical-research
description: Protocolo para investigar nuevas peticiones, bugs o mejoras de rendimiento en KromaTV con evidencia real antes de proponer o escribir código.
---

# Investigación empírica — KromaTV

Antes de opinar, diseñar o parchear un fallo, contrasta la hipótesis con fuentes primarias y pruebas locales.

## Reglas de investigación
1. **Lee el código vivo primero:** inspecciona los archivos implicados, tests existentes y `DESIGN.md` antes de suponer cómo funciona un subsistema.
2. **Separa la causa raíz antes de tocar nada:** en fallos de TV/VOD/Deportes/Addons, aísla primero si el origen es layout/UI, caché/BD local, parseo de API/Xtream o caída temporal del proveedor externo.
3. **Reproduce o falsa rápido:** escribe el test mínimo que reproduce el bug (o consulta el endpoint/payload real si es público) antes de proponer un rediseño grande.
4. **Mide antes de hablar de rendimiento:** no llames "más rápido" a un refactor sin medir antes y después con el mismo escenario y datos repetibles.
5. **Contrasta contra principios y metas:** toda propuesta nueva debe pasar el filtro de `design-principles` y `project-goals`; si añade complejidad sin mejorar ninguna prioridad real, recomiéndase descartarla.
