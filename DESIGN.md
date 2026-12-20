# KromaTV — DESIGN.md

Single source of truth for KromaTV's visual language, tokens, and UI review bar across **Desktop (Windows)**, **Android TV / Fire TV**, and **Mobile (Android OLED)**.

Inspired by *Craft*, *Impeccable*, and *Vercel Web Design Guidelines*, adapted specifically for a Flutter IPTV / VOD / EPG media player.

---

## 1. Visual Direction — Broadcast & Cinema Quiet

- **Matte charcoal surfaces** (`canvas` `#0E0F12` on desktop/TV; true OLED `#060709` on mobile) that recede behind live video and posters.
- **Warm alabaster ink** (`#F3F2EE`) instead of harsh pure white for comfortable long-session viewing in dark rooms.
- **Single disciplined accent:** tungsten-amber (`AppColors.signalAmber` `#E2A83E`) reserved for active time/progress, merit/favorites, and primary focus highlights. Do **not** introduce unrelated accent hues (e.g. random blues/purples) in chrome.
- **Semantic status colors only for meaning:**
  - `onAirRed` (`#E5484D`) — live / on-air indicators and destructive errors.
  - `playingGreen` (`#34C77B`) — active playback / connected status.

---

## 2. Color Tokens & Contrast Floors (WCAG 2.1 AA)

Source of truth:
- Desktop / TV: `lib/core/theme/app_theme.dart` (`AppColors`)
- Mobile: `lib/features/mobile/mobile_theme.dart` (`MobileColors`)

Rules:
1. **No opaque hardcoded `Color(0xFF...)` outside theme files.** Put reusable surface/tint tokens in `AppColors` or `MobileColors`. Translucent black/canvas scrims over video or backdrops are acceptable when built from `AppColors.canvas.withValues(alpha: ...)` or `Colors.black.withValues(alpha: ...)`.
2. **Minimum text contrast:**
   - Primary (`ink`) and secondary (`inkSecondary`) text must pass **≥ 4.5:1** on every surface (`canvas`, `surface`, `surfaceElevated`, `surfaceLift`).
   - Muted (`inkMuted`) text must pass **≥ 4.5:1** on `canvas` and `surface`, and **≥ 3.8:1** on elevated/lifted surfaces (never below 3.0:1).
   - Small badges (`≤ 12px`) using `onAirRed` or `signalAmber` must sit on `canvas`/`surface` or use dark ink (`AppColors.canvas`) when filled.

---

## 3. Typography

Bundled families in `pubspec.yaml`:
- **`AppFonts.sans` (`IBMPlexSans`)**: weights `400`, `500`, `600`, `700`.
- **`AppFonts.display` (`BarlowCondensed`)**: weights `600`, `700` (wordmark, editorial rank numerals, hero display).

Rules:
1. **Never request unbundled weights** (`w100`–`w300`, `w800`, `w900`). They trigger synthetic faux-bold or inconsistent fallback between Windows and Android.
2. **Prefer 2 weights per component** (`w500` + `w600`, or `w400` + `w600`). Reserve `w700` for display numerals, titles, and wordmarks.
3. **Mandatory `FontFeature.tabularFigures()`** on all clocks, EPG time ranges, playback durations, channel numbers, bitrates, and counts.
4. **Stick to integer font sizes** for crisp Windows DPI rendering (`11`, `12`, `13`, `14`, `16`, `19`, `22`, `27`). Avoid arbitrary fractions (`12.2`, `12.8`, etc.) in new code.
5. Every dynamic title, channel name, or program label must specify `maxLines` and `overflow: TextOverflow.ellipsis`.

---

## 4. Layout, Spacing & Radii

- **Spacing scale:** `4, 6, 8, 10, 12, 16, 20, 24, 28, 32`.
- **Radii tokens:** prefer `AppRadii` (`xs: 4`, `sm: 6`, `md: 8`, `lg: 10`, `xl: 14`, `pill: 999`).
- **Concentric radii:** nested containers must satisfy `innerRadius = max(0, outerRadius - padding)`.
- **Desktop minimum viewport:** `1024×640` (`lib/main.dart`). Top bars and sidebars must never overflow at `1024px` width even with long playlist names or status labels.

---

## 5. IPTV / EPG / TV-Specific Guardrails

1. **Worst-case EPG cells:** timeline cells can be as narrow as `2px–30px` when a program is short or clipped at window edges. Cells must adapt padding and hide labels/dots cleanly below width thresholds so `RenderFlex` overflow is impossible.
2. **D-Pad & keyboard focus:** every interactive desktop/TV control must use `TvFocusable` (or Material themed buttons with explicit `WidgetState.focused` borders) with a clearly visible `AppColors.focusRing` (`#F3F2EE`) or `AppColors.signalAmber` ring.
3. **Overlays over video (`media_kit`):** always place text/controls over a directional dark gradient scrim (`canvas` 0% → 85% → 96%), never directly on raw video frames.
4. **Reduced motion:** respect `MediaQuery.disableAnimationsOf(context)` — when `true`, collapse transition durations to `Duration.zero`.
5. **Empty, loading & error states:** every list, EPG row, VOD shelf, and dialog must handle empty playlists, missing logos/posters, missing EPG (`Sin programación`), and slow network states gracefully.

---

## 6. Automated UI Audit

Run before opening a PR that touches `lib/features/` or `lib/core/theme/`:

```bash
python3 tool/ui_audit.py
```

The script checks WCAG contrast ratios directly from `app_theme.dart` and `mobile_theme.dart`, flags unbundled font weights, lists opaque hardcoded colors outside theme files, and reports token drift.
