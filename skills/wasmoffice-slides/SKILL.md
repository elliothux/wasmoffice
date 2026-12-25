---
name: wasmoffice-slides
description: Design and build publication-grade editorial PowerPoint decks (.pptx) through WasmOffice's structured P39 deck pipeline (`deck_start`, `deck_page`, `audit`, `deck_build`, `deck_replace`). Use proactively whenever creating, redesigning, or polishing presentations, pitch decks, executive reviews, technical briefings, or SVG-authored slide diagrams.
version: "1.1.0"
routeRank: 10
---

# WasmOffice Editorial Slides

Load `office` first for security, workspace boundary, and receipt rules. Work top-down: lock the visual system and outline before placing a single element.

Supporting references and assets (load on demand):
- [guides/design-system.md](guides/design-system.md) — typography scale, chrome & card radius rules, 5 palettes, contrast rules.
- [guides/layout-patterns.md](guides/layout-patterns.md) — 12 distinct `1280 × 720` slide archetypes with exact coordinates (including cover vector motif, `split_comparison`, `chart_with_insight_card`, `numbered_editorial_list`).
- [guides/visual-checklist.md](guides/visual-checklist.md) — 8-item rendered PNG QA rubric and defect fix recipes.
- [assets/themes.json](assets/themes.json) — exact `#RRGGBB` tokens for all 5 preset palettes.
- `assets/icons/*.svg` — 16 clean `24×24` monochrome stroke SVG icons.

## Mandatory top-down workflow

1. **`deck_start` (lock style + outline)**
   - Pick a preset from `assets/themes.json` (or derive one 3-color `#RRGGBB` palette from the user's brand) and lock `DeckStyle`: colors, font families, typography scale, safe margins, card radii, and recurring chrome rules.
   - Write `outline.json` with a single-sentence `core_hook` and one entry per slide (`title`, `type`, `layout`, concrete `brief` with real facts/numbers, optional `image_queries`). Never repeat the same layout archetype on adjacent slides.
   - Use **only** verified user-provided or retrieved figures. Never fabricate unprovided percentages, quarters, or benchmarks.
2. **`deck_page` (one slide per step)**
   - Author **one slide per step**, re-reading `DeckStyle` and that slide's outline entry.
   - Specify exact pixel coordinates, explicit `radius` on every `roundRect`, typography roles, `#RRGGBB` colors, verbatim copy, and concise presenter `notes` (2–5 sentences adding context, not repeating slide text).
   - Keep text comfortably inside its container before advancing.
3. **Deterministic geometry `audit`**
   - Run `audit` after authoring each slide and after any edit. Clear every clip, overflow, overlap, and off-palette finding before building.
4. **`deck_build`**
   - Assemble the candidate `.pptx`. `deck_build` refuses to run if any outline page is missing or disagrees with its spec.
5. **Visual PNG inspection (8-item checklist)**
   - Render numbered PNG screenshots of **every** slide (at most 5 pages per review batch; contact sheets are overview-only). Record explicit `PASS` or `FAIL` with observed evidence for every item in [guides/visual-checklist.md](guides/visual-checklist.md).
   - Omit/refuse images if restricted content cannot be safely filtered.
6. **`deck_replace` targeted fixes**
   - Fix defects in the failing slide's source spec and call `deck_replace` for that slide only — untouched slides stay intact. Never layer new shapes over broken ones. Re-run `audit` and re-screenshot every replaced slide before requesting approval.

## Exact coordinate, chrome, and typography contract

- **Canvas**: `1280 × 720` px (`960 × 540` pt), top-left origin `(0, 0)`. `fontSizePt = fontSizePx × 0.75`.
- **Safe margins & gutters**: `64px` left/right, `48px` top/bottom default (`x: 64..1216`, `1152px` wide). Gutters: `24px` (4-col) or `32px` (2–3-col / split).
- **Content header chrome**: top hairline (`y: 36`), uppercase tracked kicker (`10pt` bold accent), display headline (`28–32pt` bold), **concise 1-line synthesis subtitle** (`13–14pt` muted) immediately beneath, optional top-right briefing tag (`11pt` muted). Footer hairline (`y: 668`) + footer title left & `N / total` right.
- **Explicit radii**: ALWAYS pass `radius: 12` on content cards, `radius: 10` on banners/number badges, `radius: 14` on pill tags, and `radius: 4` on composite chart bars. Never omit `radius` on large `roundRect` elements.
- **Wrapping & sizing**: set wrapping, auto-fit (`none`), and inner padding explicitly. Line spacing: `110%–120%` display/KPI, `125%–140%` body. Box height `>= lines × sizePt × 1.8` px. Char width estimate: CJK `≈ sizePt × 1.35` px, Latin `≈ sizePt × 0.7` px.
- **Bundled fonts**: `Liberation Sans` (Latin/numerals), `Noto Sans SC` (CJK), `DejaVu Math TeX Gyre` (math). Never embed weight words in family names.

## Editorial craft & anti-slop rules

- **Balanced dark covers (`cover_typography_hero`)**: never leave the right 40% empty. Balance left typography (top hairline `y: 44`, high-contrast kicker such as `#93C5FD`/`#60A5FA`/`#E2E8F0` on dark navy — never `#2563EB` on `#0F172A`, dual-color accent bar, `44–52pt` title, `16–18pt` subtitle) with an architectural right-side vector motif (low-opacity concentric `ellipse` rings, `line` connectors, 4–6 accent/emerald nodes).
- **Grounded card hierarchy**: KPI cards carry a `36×4 px` top-left accent micro-bar, giant figure (`42–48pt`), tinted pill delta badge (`radius: 14`), hairline divider, and 2-line caption. Dark takeaway banners (`radius: 10`) carry one `4px` left vertical accent stripe. Keep ordinary comparison/content cards clean without heavy left stripes or rainbow borders.
- **No placeholders or clutter**: zero emoji substitutes (use `assets/icons/*.svg`), zero `XX%`/`TBD`/`TODO`/`lorem`, zero corner ornaments, zero rainbow cards, zero adjacent layout repeats, zero numbered markers on unordered items.
- **Contrast & density**: `>= 4.5:1` body/caption/pills, `>= 3:1` display/KPI. Max **~80 words** per content slide (outside compact tables/axes), one core takeaway per slide, explicit units on every sibling hero number.
- **Grounded action plans**: impact/benchmark columns must cite only user-provided facts — never invent percentages, savings, or target quarters.

## Data visuals, tables, and SVG diagrams

- **Executive dual-axis / decimal trends (`chart_with_insight_card`)**: prefer a **native-shape composite editorial chart** over plain default OOXML charts when combining bars + trend line or displaying decimal axes (`$0.34–$0.92`): soft-tinted `roundRect` (`radius: 4`) bars with `5px` solid top cap strips, direct centered data labels, `#E2E8F0` horizontal gridlines, clean manual left/right axis ticks (zero floating-point artifacts, zero `"Category"` clutter), overlaid `line` segments (`flipV: true` sloping up-right, `flipV: false` sloping down-right) with `14×14 px` white-filled stroked `ellipse` markers + offset callout labels, and a crisp right-side Key Insight card (`radius: 12`).
- **Simple single-metric comparisons / shares**: native PPTX `bar`, `line`, `area`, `doughnut`, or `pie` charts paired with an insight callout.
- **Structured matrices**: native PPTX tables (`firstRow` header emphasized, subtle horizontal dividers, right-aligned numerals). Never fake tables with floating boxes.
- **Custom vector diagrams & icons (`compileSvgToPageSpec`)**: declare explicit `width`/`height`, use `<tspan>` line breaks, `<marker orient="auto-start-reverse">` arrowheads, solid `#RRGGBB` colors, and avoid filters/translucent/non-square radial gradients.
