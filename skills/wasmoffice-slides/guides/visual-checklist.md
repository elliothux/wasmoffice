# 8-Item Visual QA Checklist

Inspect rendered PNG screenshots of **every** slide (at most 5 pages per visual review batch; use contact sheets only as a secondary overview). Record an explicit `PASS` or `FAIL` with observed evidence for each of the 8 items below. Treat every defect as a pattern: search all slide specs for the same flaw before calling `deck_replace`.

| # | Check | What to inspect | Typical fix recipe |
| --- | --- | --- | --- |
| 1 | **Clipping / off-page** | Elements, titles, rings, shadows, or footer text touching/extending past `1280 × 720` or safe margins (`x: 64..1216`, `y: 36..696`). | Pull inward inside safe frame; trim copy or shrink decorative motif radius on covers. |
| 2 | **Text overflow beyond container** | Wrapped lines spilling below a card's bottom edge, overflowing pill badges, or hugging card borders. | Widen/heighten box (`lines × sizePt × 1.8` px + padding); tighten copy; adjust font size only within `design-system.md` scale. |
| 3 | **Element overlap / occlusion** | Direct bar labels colliding with trend-line callouts/markers, `"VS"` badge hiding card text, or legends crossing plot areas. | Offset callouts cleanly above/below markers (`>= 18px` clearance); shorten legend labels; restore `>= 16px` gap between siblings. |
| 4 | **Reading order / z-order** | Background fills covering text, chart bars covering gridline-linked labels or markers, or cover motif overlapping left headline. | Reorder bottom-to-top: canvas/motif -> cards/panels -> gridlines/connectors -> bars/caps -> trend line/markers -> labels/badges. |
| 5 | **Contrast / readability** | Low-contrast dark-on-dark kickers (e.g., `#2563EB` on `#0F172A`), light text on bright `#B6F028`, faint muted labels (`< 4.5:1` body, `< 3:1` display), or unreadable pill badges. | Use `accentLight` (e.g. `#93C5FD` on `#0F172A`) for dark-surface kickers; pair `#B6F028` with `#0A0A0A`; use semantic pill tokens (`positiveBg`/`positiveBorder`/`positiveText`, `infoBg`/`infoBorder`/`infoText`). |
| 6 | **Missing / placeholder / ungrounded content** | Empty right 40% on dark cover, missing synthesis subtitle, floating-point axis ticks, `"Category"` clutter, `XX%`/`TBD`/`lorem`, emoji substitutes, or **fabricated impact percentages/quarters**. | Add subtle low-contrast right-side motif on cover (`decorStroke`, `widthPt: 1` or `opacity: 0.28` with `#94A3B8`, never bright white wireframes) and leave `>= 24px` gap between cover headline and subtitle; use clean manual axis ticks; replace emoji with `assets/icons/*.svg`; remove any ungrounded metric. |
| 7 | **Arrow / connector / trend-line alignment** | Trend line sloping opposite to markers (missing `flipV: true` when sloping up-right, or wrong `flipV: false` down-right), detached arrowheads, or mismatched stroke colors. | Bind line endpoints to exact marker `(cx, cy)` centers; verify `flipV: true` for up-right (`y2 < y1`) and `flipV: false` for down-right (`y2 >= y1`); align marker ring and stroke colors. |
| 8 | **Cross-page consistency & card polish** | Large `roundRect` cards missing explicit `radiusPx: 12` (or banners/badges missing `10`, pills missing `14`), flush square accent stripes poking outside rounded dark banner corners, shifting header/footer rules, off-palette hex values, font drift, or adjacent slides repeating layouts. | Enforce explicit `radiusPx` on every `roundRect`, inset any dark-banner vertical accent stripe (`x + 12, y + 12, w: 4, h: banner.h - 24, radiusPx: 2`), lock header/footer chrome, use semantic theme tokens, and vary adjacent archetypes. |

## Verification loop rules

1. Report defects concisely by page number, region, and item # (e.g., `Slide 4, Q3 trend line — #7 Inverted slope, set flipV: true`).
2. Fix the slide in its source spec and apply `deck_replace` for that slide only — do not add overlays or disturb clean slides.
3. Preserve design intent: never invent new colors, add unrequested ornament, or alter verified copy/figures during a defect fix.
4. Re-run `audit` and re-screenshot **every** replaced slide after fixes.
5. Verify no hidden/restricted markers leak into rendered images. If a page cannot be rendered cleanly without exposing restricted content, omit that image and note the limitation.
