# 10 Visual-First Slide Layout Archetypes (`1280 × 720` px)

Every content slide prioritizes **one unmistakable focal visual** (occupying **35%–55% of canvas**, `w >= 460, h >= 320`) paired with crisp, scannable copy (**<= 160 CJK chars**, **<= 12 non-decor text boxes**). Move deeper explanations, caveats, and package lists into `notes`.

Never repeat the same archetype on adjacent content slides. Every content slide (outside cover/closing) shares the **locked header & footer chrome**:
- Top hairline: `x: 64, y: 34, w: 1152, h: 1` (`border`, `role: "decor"`)
- Kicker: `x: 64, y: 44, w: 720, h: 20` (`10pt` bold uppercase, `accent`) + optional briefing tag: `x: 920, y: 44, w: 296, h: 20` (`10pt` muted, right-aligned)
- Action headline: `x: 64, y: 66, w: 1152, h: 54` (`28–32pt` bold, `text` — keep `h: 54` so `30–32pt` CJK titles pass audit without vertical overflow)
- 1-line subtitle: `x: 64, y: 122, w: 1080, h: 28` (`13pt` muted)
- Footer hairline: `x: 64, y: 668, w: 1152, h: 1` (`border`, `role: "decor"`)
- Footer left: `x: 64, y: 676, w: 800, h: 18` (`9.5pt` muted) + counter right: `x: 1100, y: 676, w: 116, h: 18` (`9.5pt` muted, right-aligned, `N / total`)

Keep every slide to **8–18 elements** by placing complex visual diagrams, UI mockups, and schematics inside a single bespoke inline `<svg>` (`type: "image", svg: "..."`).

---

## 1. `cover_visual_hero` (Balanced cover + bespoke hero SVG artwork)
- **Use**: Opening slide — authoritative headline balanced by rich geometric/product illustration.
- **Total elements**: ~8–10.
- **Geometry**:
  - Background: `backgrounds.cover`.
  - Optional brand mark (`type: "image"`, `w: 32, h: 32`) + brand text at `(64, 52)`.
  - Left column (`x: 64..668`):
    - Kicker (`10.5pt` bold `accentLight`): `x: 64, y: 176, w: 560, h: 22`
    - Dual-segment bar: `68×5` (`accent`) + `28×5` (`positive`) at `y: 210`
    - Display title (`46–52pt` bold): `x: 64, y: 236, w: 600, h: 180` (max 2–3 crisp lines)
    - Subtitle (`16pt` muted): `x: 64, y: 440, w: 560, h: 68`
    - 1 compact metadata strip or pill row at `y: 540`
  - **Right hero SVG slot**: `{ type: "image", id: "cover_hero", x: 704, y: 116, w: 512, h: 492, svg: "<svg viewBox='0 0 512 492' ...>" }` — glowing core, concentric layers, floating document/code/format nodes, crisp connectors.

## 2. `split_svg_diagram_right` (Open left editorial thesis + right large SVG)
- **Use**: Explaining a concept, value proposition, or mechanism where a visual diagram anchors the right half.
- **Total elements**: ~12–15.
- **Geometry**:
  - **Left open text zone (`x: 64..528`, NO heavy enclosing cards)**:
    - 3 concise rows spaced cleanly (`y = 196, 336, 476`, `h: 108` each), separated only by subtle `1px` `border` hairlines (`y = 318, 458`):
      - Each row: prominent `44×44` `type: "icon"` badge (`badgePadding: 9`) at `x: 64`, bold short title (`16pt`, `x: 124, w: 400`), 1-line punchy description (`12.5pt muted`, `x: 124, w: 400`).
  - **Right bespoke SVG visual (`x: 568, y: 168, w: 648, h: 468`)**: rich inline SVG schematic, layered pipeline, ecosystem map, or interactive flow diagram with subtle dot grid, gradients, and annotated labels.

## 3. `split_svg_diagram_left` (Mirror rhythm: left SVG mockup + right steps)
- **Use**: Quickstart, developer workflow, IDE/terminal/SDK showcase, or Agent pipeline.
- **Total elements**: ~12–15.
- **Geometry**:
  - **Left bespoke SVG mockup (`x: 64, y: 168, w: 660, h: 468`)**: macOS-style terminal/editor window with traffic-light dots, syntax-highlighted install/API snippet, simulated live output panel, or step-by-step pipeline diagram.
  - **Right open numbered highlights (`x: 764..1216`, NO outer box)**:
    - 3 or 4 crisp step rows (`h: 96`, `gap: 20`): left `36×36` accent number pill (`radiusPx: 10`, `"01"`..`"04"`), bold title (`15pt`), 1-line crisp takeaway (`12pt muted`).

## 4. `full_canvas_architecture_svg` (Hero full-width SVG schematic)
- **Use**: System architecture, unified core hub-and-spoke, multi-layer stack, or Agent tool pipeline — **replaces** multi-box card walls with one cohesive, high-craft vector diagram.
- **Total elements**: **~7–9** (chrome + 1 huge SVG!).
- **Geometry**:
  - **Main SVG canvas (`x: 64, y: 160, w: 1152, h: 484`)**: bespoke `<svg viewBox='0 0 1152 484'>` with crisp layered zones, glowing central Wasm/core hub, directional bezier/orthogonal flow arrows, labeled pills, subtle dot-grid background, and balanced typography.
  - Zero redundant bottom banner! Put deep technical notes inside `notes`.

## 5. `visual_before_after` (Side-by-side schematic comparison)
- **Use**: Legacy vs modern, cloud round-trip vs local-first, fragmented vs unified — shows the difference **visually** via two diagrams instead of 32 text boxes.
- **Total elements**: ~10–12.
- **Geometry**:
  - Left schematic SVG (`x: 64, y: 172, w: 544, h: 356`): muted/danger-tinted diagram illustrating tangled hops, external services, or bottlenecks.
  - Center `"VS"` circular badge (`ellipse`, `x: 618, y: 328, w: 44, h: 44`).
  - Right schematic SVG (`x: 672, y: 172, w: 544, h: 356`): crisp accent/positive-tinted diagram illustrating the clean single-core architecture.
  - Clean caption pair beneath (`y: 548..620`): left label + 1-line verdict; right label + 1-line verdict (no thick boxed card wall).

## 6. `native_chart_spotlight` (Theme-matched chart + giant callout metrics)
- **Use**: Any quantitative comparison (binary sizes, benchmarks, version growth, breakdown, share).
- **Total elements**: ~10–12.
- **Geometry**:
  - **Light-canvas themes** (`editorial-lime`, `executive-navy`, `clean-slate`, `warm-editorial`): place a left **native PPTX `type: "chart"`** (`x: 64, y: 168, w: 744, h: 468`) — supports all 16 kinds (`column`, `bar`, `line`, `area`, `doughnut`, `pie`, `radar`, `scatter`, stacked variants).
  - **Dark-canvas theme (`midnight-signal`)**: place a left **dark-mode bespoke SVG data chart** (`type: "image"`, `x: 64, y: 168, w: 744, h: 468`, see Recipe E in [visual-illustrations.md](visual-illustrations.md)) with `#131C31` panel, `#263449` gridlines, dashed `#A3E635` target/budget reference line, gradient bars/curves, and direct value labels — NEVER drop a white native chart card onto a dark slide.
  - Right **open editorial insight rail (`x: 848..1216`)**:
    - Thin vertical accent rule (`x: 848, y: 184, w: 3, h: 420`, `decor`).
    - 2 stacked hero callouts (`48pt` bold numeral + short uppercase label + 1-line caption), separated by a subtle hairline.
    - 1 compact source line at `y: 590`.

## 7. `visual_kpi_hero` (Open editorial KPI columns + visual proportion bar)
- **Use**: At-a-glance snapshot (3–4 headline metrics with explicit units). **No heavy enclosed card walls** and **no tiny corner icons**.
- **Total elements**: ~16–18.
- **Geometry**:
  - 3 or 4 open columns (`4-col: w: 264, gap: 32` starting at `x: 64`; top hairline accent bar `w: 264, h: 2` per column at `y: 192`).
  - Inside each column:
    - **Prominent icon badge**: `{ type: "icon", w: 56, h: 56, badgePadding: 11, badgeRadiusPx: 14 }` at `(colX, 224)`.
    - Giant figure (`48–56pt` bold `text`): `y: 304, h: 72`.
    - Short metric title (`11pt` bold `accent` uppercase): `y: 382, h: 22`.
    - Concise 1-line explanation (`12pt muted`): `y: 412, h: 52`.
  - **Bottom visual anchor (`x: 64, y: 500, w: 1152, h: 120`)**: a sleek full-width inline SVG visual strip (e.g., proportional composition bar, architecture silhouette strip, or compact 4-node capability diagram) — **NOT** a redundant dark text banner.

## 8. `visual_timeline_roadmap` (Full-width SVG trajectory)
- **Use**: Release evolution, milestones, version growth, or phased roadmap.
- **Total elements**: **~7–8** (chrome + 1 huge SVG!).
- **Geometry**:
  - Full-width bespoke SVG (`x: 64, y: 164, w: 1152, h: 468`): smooth rising bezier trajectory curve with gradient area wash underneath, glowing milestone nodes (`r="10"` + outer halo), floating dark/elevated callout cards with version pill + short title + 1-line metric.

## 9. `executive_matrix_clean` (Clean native PPTX table — max 5×4)
- **Use**: Release highlights, feature matrix, or decision table (use **at most 1 table slide** per deck unless user asks for dense matrices).
- **Total elements**: ~8–10.
- **Geometry**:
  - Native PPTX `type: "table"` at `x: 64, y: 168, w: 1152, h: 388`: max **5 data rows + 1 header row**, max **4 columns**, <= 10 words per cell, clear `colWidths`, `rowHeights`, `headerFill`, `headerColor`, `stripeFill`.
  - Compact visual legend / status pill strip below (`y: 576..626`) or concise 1-line takeaway.

## 10. `closing_visual_cta` (Statement + bespoke CLI/brand SVG + 3 open actions)
- **Use**: Closing slide driving action (GitHub repo, npm install, docs).
- **Total elements**: ~14–16.
- **Geometry**:
  - Top hero band (`y: 0..312`, dark `surfaceAlt` fill):
    - Left (`x: 64..700`): kicker + bold closing headline (`40–44pt`) + 1-line hook.
    - Right (`x: 744, y: 56, w: 472, h: 204`): bespoke inline SVG terminal/brand card showing real install command (e.g., `npm install @wasmoffice/node`) or brand logo composition.
  - Bottom 3 open action columns (`y: 368..596`, `w: 356, gap: 42`, subtle top hairline only):
    - Prominent `52×52` `type: "icon"` badge (`badgePadding: 10`), bold action title (`17pt`), 1-line concrete URL/command (`12pt accent`).
  - Footer metadata + counter at `y: 668..696`.
