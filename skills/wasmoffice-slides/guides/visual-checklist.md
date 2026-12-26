# 8-Item Visual QA Checklist (v2.0)

Inspect rendered PNG screenshots of **every** slide via `read_image` (at most 5 pages per review batch). Record an explicit `PASS` or `FAIL` with observed evidence for every item below. Treat every defect as a pattern across the deck before calling `wasmoffice_deck_replace`.

| # | Check | What to inspect | Typical fix recipe |
| --- | --- | --- | --- |
| 1 | **Clipping / off-page** | Elements, titles, SVG labels, or footer text touching/extending outside `1280 × 720` or safe margins (`x: 64..1216`, `y: 36..696`). | Pull inward; shorten labels or expand SVG `viewBox` padding. |
| 2 | **Text overflow / SVG text clipping** | Wrapped lines spilling below containers, overflowing pill badges, or text inside `<svg>` touching box edges / clipping on right. | Widen container, tighten copy, move prose to `notes`, or reduce SVG font-size slightly inside safe padding (`>= 18px`). |
| 3 | **Element overlap / occlusion** | Labels colliding with arrows, icons overlapping text, legends crossing chart data, or SVG nodes touching. | Adjust coordinates for `>= 16px` gap; shorten legend labels; move SVG callouts outside paths. |
| 4 | **Reading order / z-order** | Background fills covering text, connector lines slicing across cards, or cover visual colliding with headline. | Order bottom-to-top: background -> decorative grid -> connectors -> nodes/cards -> labels. |
| 5 | **Contrast / readability / theme harmony** | Low-contrast kickers (e.g., `#2563EB` on `#0F172A`), unreadable text on bright fills, faint muted captions (`< 4.5:1` body, `< 3.0:1` display), dim `#64748B` prose inside dark SVGs, or a **bright white native chart box pasted onto a dark slide** (`midnight-signal`). | Use `accentLight` on dark surfaces; brighten SVG prose to `#94A3B8`/`#CBD5E1`; replace white chart boxes on dark slides with a bespoke dark-mode inline SVG chart (Recipe E). |
| 6 | **Visual richness & anti-text-wall (CRITICAL)** | **FAIL** if ANY of these occur: (a) a content slide has **> 180 CJK chars** of prose or dense bordered text-card walls; (b) **zero focal visual** (`svg`/`image`/`chart`/`table` with `w>=460, h>=320`) across >= 2 consecutive content slides or `< 70%` deck focal coverage; (c) tiny `20px` corner icons acting as the sole visual; (d) hand-drawn plain rectangles substituting for a chart; (e) **collapsed/flat code indentation** inside a code mockup SVG; (f) empty right 40% on cover; (g) `XX%`/`TBD`/`lorem`, emoji substitutes, or fabricated figures. | Replace text-card walls with a bespoke inline SVG diagram/mockup or theme-matched chart; move detail into `notes`; enlarge icons to `52–64px`; fix code indentation with explicit `x` offsets. |
| 7 | **Connector / arrow / font polish** | Detached arrowheads, inverted connector slopes, or serif/broken fallback font glyphs inside SVG `<text>`. | Attach arrows cleanly between node edges; verify `font-family="PingFang SC, Hiragino Sans GB, Noto Sans SC, Liberation Sans, sans-serif"` inside SVG. |
| 8 | **Cross-page consistency & native pipeline** | Adjacent slides repeating the same layout, inconsistent icon registries (`kubai` mixed with `outline`), shifting header/footer chrome, off-palette hex values, excessive bottom dark banners (`> 2` per deck), or unverified build bypassing `wasmoffice_deck_*`. | Vary adjacent archetypes, lock one icon registry, use `styleTokens` verbatim, drop excess bottom banners, and fix solely via `wasmoffice_deck_replace`. |

## Verification Loop

1. Report defects concisely: `Slide N, <region> — #item: <finding & fix>`.
2. Fix failing slides using `wasmoffice_deck_replace({ deckId, pageIndex, ... })` — untouched slides stay intact.
3. Re-run `wasmoffice_deck_audit` and `wasmoffice_deck_render` on every replaced slide, and inspect the new PNG via `read_image`.
4. Never hide or skip restricted slides; disclose any redaction block clearly.
