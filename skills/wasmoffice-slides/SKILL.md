---
name: wasmoffice-slides
description: Design and build visual-first, publication-grade PowerPoint decks (.pptx) through WasmOffice's native P39 deck pipeline (`deck_start`, `resources`, `deck_page`, `deck_audit`, `deck_build`, `deck_render`, `deck_replace`). Use proactively whenever creating, redesigning, or polishing presentations, pitch decks, product briefings, technical architecture reviews, or SVG-illustrated slides.
version: "2.0.0"
routeRank: 10
---

# WasmOffice Visual-First Slides (v2.0)

Load `office` first for workspace isolation, security, and receipt rules. Build **visual-first editorial keynotes** where diagrams, bespoke SVG illustrations, native charts, and clean visual hierarchies carry the story — never walls of bordered text boxes.

Supporting guides and assets (load on demand via `get_skill({ skill: "wasmoffice-slides", relativePath: "..." })` or `wasmoffice_get_skill`):
- [guides/design-system.md](guides/design-system.md) — canvas grid, typography scale, 5 palettes, contrast rules.
- [guides/layout-patterns.md](guides/layout-patterns.md) — 10 visual-first `1280 × 720` slide archetypes with exact slots for large SVG visuals, native charts, and open editorial KPIs.
- [guides/visual-illustrations.md](guides/visual-illustrations.md) — 4 complete SVG visual recipes (architecture hub, before/after schematic, macOS terminal/code mockup, roadmap timeline), native PPTX `chart` / `table` JSON schemas, and prominent `icon` badges.
- [guides/visual-checklist.md](guides/visual-checklist.md) — 8-item visual QA rubric (including anti-text-wall gates).
- [assets/themes.json](assets/themes.json) — exact `#RRGGBB` tokens for all 5 preset palettes.
- `assets/icons/*.svg` — 16 minimal `24×24` monochrome outline SVG icons (`outline:<name>`).

## Mandatory Native Pipeline (Zero Script Workarounds)

Execute every deck directly through WasmOffice's structured deck tools so the user watches every slide render live in the WasmOffice tab:

1. **`wasmoffice_deck_start({ title, theme, outline, layouts })`**
   - Pick one preset (`midnight-signal`, `editorial-lime`, `executive-navy`, `warm-editorial`, or `clean-slate`) and pass an ordered `outline` plus matching `layouts` from [guides/layout-patterns.md](guides/layout-patterns.md).
   - Never repeat the same layout archetype on adjacent content slides.
   - Reuse the returned `styleTokens` (`colors`, `backgrounds`, `fonts`) verbatim — no extra guesswork needed.
2. **`wasmoffice_resources({ action: "find", query, registry: "kubai" })`**
   - Lock **one** icon registry (`kubai`, `kubai-soft`, or `outline`) for the entire deck before drawing slides. Supports English, Chinese, and developer aliases (`pdf`, `wasm`, `sdk`, `github`, `agent`, `cli`, `crdt`).
3. **`wasmoffice_deck_page({ deckId, pageIndex, title, layout, notes, elements })`**
   - Author **one slide per step** in order (`0..N-1`). Every call streams the live slide directly into the user's right-sidebar preview.
   - Keep each slide payload lean (**8–18 elements**): place complex diagrams, layered stacks, terminal windows, and conceptual art inside **one cohesive inline SVG** (`{ type: "image", x, y, w, h, svg: "<svg ...>...</svg>" }`) instead of 40 tiny fragmented rectangles.
   - Put detailed facts, package lists, sources, and caveats inside the **`notes`** field (speaker notes) instead of cramming paragraphs onto the slide canvas.
   - Use only verified user-provided or retrieved figures. Never fabricate unprovided percentages, dates, or benchmarks.
4. **`wasmoffice_deck_audit({ deckId })`**
   - Clear **every** error AND **every** warning (`VISUAL_DEFICIT`, `TEXT_DENSITY_HIGH`, `LOW_CONTRAST`, `CONTENT_OVERLAP`, `deckWarnings`) before building.
5. **`wasmoffice_deck_build({ deckId, filename: "<descriptive-name>.pptx" })`**
   - Assemble the verified `.pptx` directly inside the workspace with a readable filename.
6. **`wasmoffice_deck_render({ deckId })`**
   - Renders numbered PNGs to disk and returns their `path` values. Call `read_image` on **every** slide PNG (at most 5 per batch) and record an explicit `PASS` / `FAIL` for each item in [guides/visual-checklist.md](guides/visual-checklist.md).
7. **`wasmoffice_deck_replace({ deckId, pageIndex, title, layout, notes, elements })`**
   - Fix only failing slides in place, then re-run `wasmoffice_deck_audit` and `wasmoffice_deck_render` for the replaced slide(s).

**Never bypass the native pipeline.** Do NOT write local Node/Python build scripts (`build-pages.mjs`, `python-pptx`, direct `dist/` imports) to generate, audit, or assemble slides. Always drive creation and editing through `wasmoffice_deck_*`.

## Visual-First Budget & Anti-Text-Wall Rules

1. **Focal visual on >= 70% of content slides**: every deck MUST give at least 70% of its content slides a **large focal visual occupying 35%–55% of canvas (`w >= 460, h >= 320`)** — either a bespoke multi-layer inline SVG diagram/illustration/mockup (`type: "image", svg: "..."`) or a native PPTX `type: "chart"` (or clean `type: "table"` on at most 1 slide).
2. **Strict copy budget per content slide**: keep body text to **<= 160 CJK chars (or ~60–80 English words)** across **<= 12 non-decor text boxes** (excluding header/footer chrome and chart/table cells). Move explanations, footnotes, and technical detail into `notes`.
3. **Eliminate text-card walls**: avoid stacking 3–4 heavy bordered text boxes + a bottom takeaway bar on consecutive slides. Use open typography, whitespace, hairline dividers, and large visuals. Use a bottom takeaway banner on **at most 1–2 slides** across an entire deck.
4. **Prominent icons (never microscopic corner dots)**: when icons anchor KPI or action columns, render them prominently (`w: 52–64, h: 52–64`, `badgePadding: 10`). Never treat tiny `20px` corner icons as a slide's sole visual.
5. **Charts matched to canvas theme**:
   - On **light-canvas themes** (`editorial-lime`, `executive-navy`, `clean-slate`, `warm-editorial`), use native `type: "chart"` (all 16 PPTX kinds supported).
   - On **dark-canvas themes** (`midnight-signal`), render data charts as **bespoke dark-mode inline SVG charts** (`type: "image", svg: "..."`, see Recipe E in [guides/visual-illustrations.md](guides/visual-illustrations.md)) with `#131C31` panel, dashed gridlines, target reference line, gradient bars/curves, and direct value labels — NEVER drop a white native chart box onto a dark `#0B1120` slide.
6. **Balanced dark covers (`cover_visual_hero`)**: pair left display typography (`x: 64..660`) with a bespoke right-side inline SVG hero illustration (`x: 716, y: 120, w: 500, h: 480`). On dark navy (`#0F172A`), use high-contrast accent kickers (`#93C5FD` / `#7DD3FC` / `#38BDF8`), never low-contrast `#2563EB`.

## Element Key Quick Reference (No Schema Grepping Needed)

- `text`: `{ type: "text", x, y, w, h, text, sizePt, bold?, color, align?, valign?, wrap?, lineSpacingPct?, spacingPt?, style?, role? }` (or `paragraphs: [{ align?, runs: [{ text, sizePt, bold?, color }] }]`; **never** use `fontSizePt` or `fontSizePx`).
- `shape`: `{ type: "shape", shape: "rect"|"roundRect"|"ellipse"|"line", x, y, w, h, fill?, stroke?: { color, widthPt }, radiusPx?, role?: "decor"|"card"|"content", tailEnd? }`.
- `image`: `{ type: "image", x, y, w, h, svg: "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 W H'>...</svg>", alt? }`.
- `icon`: `{ type: "icon", icon: "kubai:<name>", x, y, w, h, color, badgeFill?, badgeRadiusPx?, badgePadding? }`.
- `chart` (light themes only): `{ type: "chart", chart: "column"|"bar"|"line"|"doughnut"|..., x, y, w, h, title, categories, series: [{ name, values }], colors, legend }`.
- `table`: `{ type: "table", x, y, w, h, rows, colWidths, rowHeights, headerFill, headerColor, stripeFill, border, sizePt }`.

## Exact Coordinate, Font & Contrast Contract

- **Canvas**: `1280 × 720` px (`960 × 540` pt), top-left origin `(0, 0)`. `fontSizePt = fontSizePx × 0.75`.
- **Safe frame**: `64px` left/right margins (`x: 64..1216`, `1152px` wide), header `y: 34..150` (headline box `h: 54` for `28–32pt` CJK!), content body `y: 162..644`, footer `y: 668..696`.
- **Explicit radii**: set `radiusPx: 12` on cards, `10` on banners/badges, `14` on pill tags.
- **Bundled fonts**: `Liberation Sans` (Latin/numerals), `Noto Sans SC` (CJK), `DejaVu Math TeX Gyre` (math). Inside inline `<svg>`, declare `font-family="PingFang SC, Hiragino Sans GB, Noto Sans SC, Liberation Sans, sans-serif"` so both local macOS `rsvg-convert` and headless Linux render crisp CJK sans-serif text.
- **Contrast**: `>= 4.5:1` for body/captions/pills, `>= 3.0:1` for display headlines/KPIs.
- **No placeholders**: zero `XX%` / `TBD` / `TODO` / `lorem`, zero emoji substitutes, zero adjacent layout repeats, zero unverified claims.
