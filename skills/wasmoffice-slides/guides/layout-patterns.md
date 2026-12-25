# 12 Slide Layout Patterns (`1280 × 720` px)

Never repeat the same archetype on consecutive slides. Unless noted as cover/divider/closing, every content slide shares the **locked header & footer chrome**:
- Top hairline rule: `x: 64, y: 36, w: 1152, h: 1` (`border`)
- Uppercase tracked kicker: `x: 64, y: 48, w: 760, h: 20` (`10pt` bold, accent) + optional top-right briefing tag: `x: 920, y: 48, w: 296, h: 20` (`11pt` muted, right-aligned)
- Display headline: `x: 64, y: 72, w: 1152, h: 44` (`28–32pt` bold, `text`)
- Concise 1-line synthesis subtitle: `x: 64, y: 120, w: 1080, h: 28` (`13–14pt` regular, `muted`)
- Footer hairline rule: `x: 64, y: 668, w: 1152, h: 1` (`border`)
- Footer title left: `x: 64, y: 676, w: 800, h: 20` (`10pt` muted) + slide counter right: `x: 1100, y: 676, w: 116, h: 20` (`10pt` muted, right-aligned, `N / total`)

Always set explicit `radius` on `roundRect` shapes (`12` cards, `10` banners/badges, `14` pills, `4` chart bars).

## 1. `cover_typography_hero` (Balanced dark cover + right vector motif)
- **Use**: Opening slide — authoritative editorial typography balanced by a right-side architectural geometric motif (never leave the right 40% empty).
- **Geometry**:
  - Background: `backgrounds.cover` (e.g., `#0F172A` navy or `#0A0A0A` obsidian).
  - Top hairline rule: `x: 64, y: 44, w: 1152, h: 1` (`decorStroke`).
  - Left column (`x: 64..740`):
    - High-contrast kicker (`10.5pt` bold uppercase tracked): `x: 64, y: 164, w: 580, h: 24`. On dark covers, use `accentLight` (e.g., `#93C5FD` on `#0F172A`) — **never** `#2563EB` on `#0F172A`.
    - Dual-color accent bar: primary segment `x: 64, y: 200, w: 68, h: 5` (`accentLight` or `accent`) + secondary segment `x: 138, y: 200, w: 28, h: 5` (`positive`).
    - Bold display title (`44–52pt` bold, max 3 lines, `inverseText`): `x: 64, y: 226, w: 740, h: 204`.
    - Muted subtitle (`16–18pt`, high-contrast `#CBD5E1`): leave `>= 24px` vertical breathing room beneath headline (`y >= title.y + title.h + 24`, e.g., `x: 64, y: 454, w: 600, h: 76`).
  - Right architectural geometric motif (`x: 780..1240, y: 120..580`, pure vector, behind nothing important):
    - 3 concentric thin `ellipse` rings (`stroke: { color: "decorStroke", widthPt: 1 }` or `opacity: 0.28` with `#94A3B8` — subtle and atmospheric, never bright white wireframes): e.g. `380×380`, `268×268`, `156×156` centered at `(1010, 350)`.
    - 4–5 subtle diagonal/radial `line` network connectors (`stroke: { color: "decorStroke", widthPt: 1 }`) linking ring intersections (remember `flipV: true` for up-right slopes).
    - 4–6 small solid node dots (`ellipse`, `10×10` to `16×16 px`) in `accentLight` and `positive` placed exactly on ring intersections.
  - Footer hairline: `x: 64, y: 656, w: 1152, h: 1` (`decorStroke`); metadata row `y: 668..692` (`#94A3B8`, `10.5pt`).

## 2. `kpi_cards_row` (KPI cards + dark takeaway banner)
- **Use**: 3–4 headline metrics with explicit units, tinted delta pills, and a bottom executive takeaway.
- **Geometry**:
  - 3 cards (`w: 362`, `gap: 33`) or 4 cards (`w: 270`, `gap: 24`), `y: 176, h: 296`, `roundRect` (`radius: 12`, fill `surface`, `1px border`).
  - Inside each card (`24px` inset padding):
    - Top-left accent micro-bar: `36×4 px` (`radius: 2`, fill `accent`).
    - Uppercase metric label (`10pt` bold `muted`, `h: 20`) at `cardY + 42`.
    - Giant bold KPI figure (`42–48pt` bold `text`, `h: 68`) at `cardY + 68`.
    - Tinted pill delta badge (`roundRect`, `radiusPx: 14`, `h: 26`, auto-sized `w: 96..160`): positive `positiveBg` fill + `positiveBorder` stroke + `positiveText` bold `11pt` text; neutral/ratio `infoBg` fill + `infoBorder` stroke + `infoText` bold `11pt` text — at `cardY + 148`.
    - Thin hairline divider (`h: 1`, fill `border`) at `cardY + 194`.
    - Concise 2-line caption (`12pt muted`, `h: 56`) at `cardY + 210`.
  - Dark bottom takeaway banner: `x: 64, y: 508, w: 1152, h: 124`, `roundRect` (`radiusPx: 10`, fill `surfaceAlt`).
    - Inset vertical accent stripe: **ALWAYS** inset inside the rounded banner (`x: banner.x + 12, y: banner.y + 12, w: 4, h: banner.h - 24, radiusPx: 2`, fill `accentLight` or `positive`) — **never** place flush at `banner.x` where square corners poke outside the `radiusPx: 10` banner edge!
    - Text inside (`x: 96, w: 1084`): bold lead sentence (`15pt inverseText`) + concise supporting line (`12.5pt #CBD5E1`).

## 3. `split_comparison` (Dual-card key/value comparison + VS badge)
- **Use**: Before/after, legacy vs target, or Option A vs Option B.
- **Geometry**:
  - Left card: `x: 64, y: 176, w: 552, h: 324`, `roundRect` (`radius: 12`, fill `surface`, `1px border`).
  - Right card (recommended/target): `x: 664, y: 176, w: 552, h: 324`, `roundRect` (`radius: 12`, fill `surface`, `1px` accent or `border` stroke).
  - Centered dark circular `"VS"` badge straddling the 48px center gap: `ellipse`, `x: 618, y: 316, w: 44, h: 44`, fill `surfaceAlt`, `2px` `background` ring, centered bold `11pt` `"VS"` (`inverseText`).
  - Inside each card (`28px` padding): header row (`kicker` + `cardTitle`, `h: 56`), followed by 3–4 **horizontal key-left / bold-value-right** rows (`h: 52` each, separated by `1px border` hairline rules): metric name on left (`13pt muted`), bold value on right (`15pt bold`, highlighted in `#047857`/accent **only** on winning metrics).
  - Dark bottom synthesis banner: `x: 64, y: 524, w: 1152, h: 112`, `roundRect` (`radius: 10`, fill `surfaceAlt`) + `4px` left vertical accent stripe (`x: 64, y: 524, w: 4, h: 112`).

## 4. `chart_with_insight_card` (Native-shape composite editorial chart + Key Insight card)
- **Use**: Quarterly/multi-metric executive trends — especially dual-axis bar + line or non-integer decimal series (e.g., `$0.34–$0.92`) where default OOXML charts produce awkward axis ticks or `"Category"` clutter.
- **Geometry (example values illustrate formatting only — replace with verified user data)**:
  - Left chart panel: `x: 64, y: 176, w: 776, h: 460`, `roundRect` (`radius: 12`, fill `surface`, `1px border`).
    - Top-left clean legend (`x: 92, y: 198, h: 22`): `12×12` `rect` bar swatch (`accent` tint) + label, `12×12` stroked `ellipse` marker + label (`11pt muted`).
    - Plot area: `x: 148, y: 248, w: 604, h: 320` (baseline `y: 568`).
    - 5 thin `#E2E8F0` horizontal gridlines at `y: 248, 328, 408, 488, 568` (`w: 604, h: 1`).
    - Manual left axis ticks (`x: 84, w: 54`, right-aligned `10pt muted`, zero floating-point artifacts): e.g. `600B`, `450B`, `300B`, `150B`, `0`.
    - Manual right axis ticks (`x: 760, w: 56`, left-aligned `10pt muted`): e.g. `$1.00`, `$0.75`, `$0.50`, `$0.25`, `$0.00`.
    - 4 category slots centered at `x = 223, 374, 525, 676` (`w: 76` bar width, category labels at `y: 582, h: 22`, `11pt` bold `muted`):
      - Bar body: `roundRect` (`radius: 4`, soft-tinted fill e.g. `#DBEAFE` or `#EFF6FF`, `1px #93C5FD` subtle stroke) rising from `y: 568`.
      - Solid top cap strip: `rect` (`w: 76, h: 5`, fill `accent` e.g. `#2563EB`) flush at the bar's top edge.
      - Direct bold bar label (`12pt bold text`, e.g., `180B`, `265B`, `390B`, `540B`) centered `24px` directly above the bar cap (never colliding with line marker).
    - Overlaid trend line (`#059669` / `accent2`, `2.5px` stroke):
      - Connect consecutive `(cx, cy)` point centers using `line` segments. Set **`flipV: true`** when sloping **up-right** (`y2 < y1`), and **`flipV: false`** when sloping **down-right** (`y2 >= y1`).
      - Hollow white-filled stroked `ellipse` markers (`14×14 px`, fill `#FFFFFF`, `2.5px` stroke `#059669`) centered at each `(cx, cy)`.
      - Direct bold callout labels (`11.5pt bold #047857`, e.g., `$0.92`, `$0.68`, `$0.49`, `$0.34`) cleanly offset `22px` above (or `18px` below if near a bar label) each marker.
  - Right Key Insight card: `x: 868, y: 176, w: 348, h: 460`, `roundRect` (`radius: 12`, fill `surface`, `1px border`, `28px` padding) — or `surfaceAlt` dark variant for dramatic contrast:
    - Uppercase kicker (`10pt` bold accent, `h: 20`).
    - First giant callout stat (e.g., `63%`, `46pt` bold `accent`, `h: 64`) + concise bold title + 1–2 line explanation (`12pt muted`).
    - Thin hairline divider (`h: 1`, fill `border`).
    - Second giant callout stat (e.g., `3.0×`, `46pt` bold `accent2`, `h: 64`) + concise bold title + 1–2 line explanation (`12pt muted`).
    - Source citation pinned at bottom (`10pt muted`, `h: 22`).

## 5. `numbered_editorial_list` (4 stacked action-plan cards)
- **Use**: Ranked priorities, 4-step rollout, or executive action plan (ordered items only).
- **Geometry**:
  - 4 stacked full-width horizontal cards on `#F8FAFC` / `background` canvas:
    - `x: 64, w: 1152, h: 108, gap: 16` -> `y = 172, 296, 420, 544` (bottom edge `652`, clean margin above `y: 668` footer rule).
    - `roundRect` (`radius: 12`, fill `#FFFFFF` / `surface`, `1px #CBD5E1` / `border`).
  - Left rounded-square number badge: `x: 88, y: cardY + 28, w: 52, h: 52`, `roundRect` (`radius: 10`, fill `accent`), centered bold `20pt` white `"01"`..`"04"` (`accentInk`).
  - Center action block (`x: 164, y: cardY + 20, w: 696`): bold title (`16pt text`, `h: 28`) + crisp 2-line description (`12.5pt muted`, `h: 44`, `y: cardY + 50`).
  - Thin vertical divider: `x: 888, y: cardY + 20, w: 1, h: 68` (`border`).
  - Right grounded impact/benchmark column (`x: 912, y: cardY + 18, w: 280`):
    - Uppercase label (`10pt bold muted`, `h: 18`)
    - Bold impact takeaway (`14pt bold accent`, `h: 28`)
    - Sub-label / owner / source (`11pt muted`, `h: 22`)
    - **Grounding rule**: populate strictly from user-provided facts; if no target figure was given, state the qualitative outcome or owner — **never** fabricate percentages or quarters.

## 6. `process_flow_horizontal` (3–4 step horizontal flow)
- **Use**: Sequential workflow or pipeline stages.
- **Geometry**: 4 step cards (`w: 264, gap: 32`) or 3 (`w: 356, gap: 42`) at `y: 212, h: 324` (`roundRect`, `radius: 12`, `surface`, `1px border`). Horizontal connector line + `<marker orient="auto-start-reverse">` spanning badges (`40×40`, `radius: 10`, `accent` fill, `accentInk` `"01"`..`"04"`). Dark takeaway banner below (`x: 64, y: 564, w: 1152, h: 72, radius: 10`, `4px` left vertical accent stripe).

## 7. `hub_and_spoke` (Central architecture diagram)
- **Use**: Core engine feeding 4–6 modules.
- **Geometry**: Central hub `x: 490, y: 312, w: 300, h: 168` (`roundRect`, `radius: 12`, `surfaceAlt`, `inverseText`). Four outer spoke cards (`w: 310, h: 136`, `radius: 12`, `surface`, `1px border`) at `(64, 192)`, `(906, 192)`, `(64, 468)`, `(906, 468)`. Straight/orthogonal connectors with `<marker orient="auto-start-reverse">` routed cleanly between edges (`flipV` matched to slope).

## 8. `timeline_horizontal` (Milestone roadmap)
- **Use**: 4–5 dated milestones (only verified dates).
- **Geometry**: Horizontal spine `x: 64, y: 396, w: 1152, h: 2` (`text`), 4–5 circular nodes (`16×16 ellipse`, `accent` fill, `2px background` ring) along `y: 389`. Alternating description cards (`w: 220, radius: 12`, `surface`, `1px border`) above (`y: 212..356`) and below (`y: 432..576`) linked by `1px border` vertical ticks.

## 9. `bar_chart_takeaway` (Native bar chart + dark takeaway panel)
- **Use**: Simple single-axis category comparison without dual-axis decimal overlays.
- **Geometry**: Left native PPTX `bar` chart (`x: 64, y: 176, w: 720, h: 460`, subtle horizontal gridlines, direct labels, single focal `accent` series). Right dark takeaway panel (`x: 816, y: 176, w: 400, h: 460`, `roundRect`, `radius: 12`, `surfaceAlt`, `4px` left accent stripe, kicker, `sectionTitle`, 3 bullets, source caption).

## 10. `kpi_doughnut_breakdown` (Headline metric + native doughnut)
- **Use**: Part-to-whole composition anchored by one dominant total (`<= 5` slices; group tail into "Other").
- **Geometry**: Left total & legend card (`x: 64, y: 176, w: 500, h: 460`, `roundRect`, `radius: 12`, `surface`, `1px border`, `kpi` total + `48px` legend rows with `12×12` swatch and right-aligned `%`). Right native PPTX `doughnut` chart (`x: 604, y: 176, w: 580, h: 460`, `50%–60%` hole).

## 11. `executive_table` (Structured decision matrix)
- **Use**: Feature comparisons, risk registers, owners & milestones (`<= 6` columns).
- **Geometry**: Native PPTX table `x: 64, y: 176, w: 1152, h: 380` (header row `h: 52` in `surfaceAlt`/`inverseText`, 4–6 data rows `h: 54–64` alternating `background`/`surface`, hairline horizontal borders only, right-aligned numerals). Dark takeaway banner or footnote at `y: 576..640` (`radius: 10`).

## 12. `statement_divider` / `closing_summary_cta` (Section break & closing)
- **`statement_divider`**: Full-bleed `surfaceAlt` background, high-contrast kicker (`#93C5FD`/bright accent), short `64×6 px` accent bar, `42–48pt` bold `inverseText` statement (`x: 64, y: 244, w: 960`), `subtitle` (`#CBD5E1`), subtle right-side concentric ring motif matching the cover.
- **`closing_summary_cta`**: Top dark band (`x: 0, y: 0, w: 1280, h: 276`, fill `surfaceAlt`) with `4px` accent rule, high-contrast kicker, `44pt` bold `inverseText` headline, core hook echo. Bottom 3 crisp action cards (`y: 320, h: 224, w: 362, gap: 33, radius: 12`, `surface`, `1px border`), footer hairline + contact/source line (`y: 656..692`).
