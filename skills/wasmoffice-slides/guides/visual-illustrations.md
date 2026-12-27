# Visual Illustrations, Native Charts, Tables & Icons

Every content slide needs a clear **visual center of gravity**. Combine bespoke inline `<svg>` illustrations/mockups (`type: "image", svg: "..."`), native PPTX `chart` and `table` objects, and prominent `resources` icon badges (`52–64px`).

## 0. Complete `DeckElement` JSON Quick Reference

Author slides directly using these exact keys — **never** grep repository TypeScript files for schemas, and **never** use `fontSizePt` / `fontSizePx`:

```json
[
  { "type": "shape", "shape": "rect", "x": 64, "y": 34, "w": 1152, "h": 1, "fill": "border", "role": "decor" },
  { "type": "text", "x": 64, "y": 66, "w": 1152, "h": 54, "text": "Action Headline", "sizePt": 30, "bold": true, "color": "text", "align": "left", "valign": "t" },
  { "type": "text", "x": 64, "y": 122, "w": 960, "h": 28, "paragraphs": [{ "align": "left", "lineSpacingPct": 125, "runs": [{ "text": "Short subtitle.", "sizePt": 13, "color": "muted" }] }] },
  { "type": "shape", "shape": "roundRect", "x": 64, "y": 168, "w": 360, "h": 120, "fill": "surface", "stroke": { "color": "border", "widthPt": 1 }, "radiusPx": 12, "role": "card" },
  { "type": "icon", "icon": "kubai:cpu", "x": 88, "y": 192, "w": 56, "h": 56, "color": "accent", "badgeFill": "infoBg", "badgeRadiusPx": 14, "badgePadding": 11 },
  { "type": "image", "x": 568, "y": 168, "w": 648, "h": 468, "alt": "Architecture diagram", "svg": "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 648 468'>...</svg>" }
]
```

## 1. Inline SVG Markup Rules

- Always declare `xmlns="http://www.w3.org/2000/svg"` and an explicit `viewBox="0 0 W H"` matching the element's `w:h`.
- Use crisp sans-serif fallback font family for **all** `<text>` nodes inside SVG:
  ```
  font-family="PingFang SC, Hiragino Sans GB, Noto Sans SC, Liberation Sans, sans-serif"
  ```
- Match the deck's exact `styleTokens.colors` hex values — keep gradients cohesive (2–3 tones + dark surface layers).
- Keep secondary readable body text inside dark SVGs at `#94A3B8` or `#CBD5E1` (never dim `#64748B` on `#0B1120` for descriptions).
- Distribute SVG content evenly inside the `viewBox` with balanced top/bottom padding (`~24–32px`; no empty header bands).
- Center radial glow halos on the exact `(cx, cy)` of their target node, connect timeline milestones with an explicit horizontal spine line, and keep arrow/connector text labels `>= 10px` clear of arrow shafts.
- **Supported richly** (rendered at 2x DPI via `rsvg-convert`): `<defs>`, `<linearGradient>`, `<radialGradient>`, `<pattern>` (dot grids!), `<filter>` (soft glow/shadow), `<clipPath>`, `<path>`, `<rect rx>`, `<circle>`, `<ellipse>`, `<polygon>`, `<polyline>`, `<line>`, `<text>`.
- **Forbidden (blocked by sanitizer)**: `<script>`, `<foreignObject>`, inline `on*=` handlers, `javascript:`, `<!ENTITY>`, and external URLs (`http://`, `https://`, `file://`).
- Never overlap SVG `<text>` with paths or borders. Leave generous inner padding (`>= 18px`).

---

## 2. Five Production-Grade SVG Visual Recipes

Adapt colors to the active `DeckStyle` (`midnight-signal` tokens shown below: `#0B1120` bg, `#131C31` surface, `#1E293B` surfaceAlt, `#263449` border, `#38BDF8` accent, `#7DD3FC` accentLight, `#A3E635` positive, `#F8FAFC` text, `#94A3B8` muted).

### Recipe A — Layered Architecture / Hub-and-Spoke (`1152×484`)
```xml
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1152 484" font-family="PingFang SC, Hiragino Sans GB, Noto Sans SC, Liberation Sans, sans-serif">
  <defs>
    <pattern id="dots" width="24" height="24" patternUnits="userSpaceOnUse">
      <circle cx="2" cy="2" r="1.1" fill="#263449" opacity="0.7"/>
    </pattern>
    <radialGradient id="coreGlow" cx="50%" cy="50%" r="50%">
      <stop offset="0%" stop-color="#38BDF8" stop-opacity="0.32"/>
      <stop offset="100%" stop-color="#38BDF8" stop-opacity="0"/>
    </radialGradient>
    <linearGradient id="coreGrad" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0%" stop-color="#0F2540"/>
      <stop offset="100%" stop-color="#131C31"/>
    </linearGradient>
    <marker id="arr" viewBox="0 0 10 10" refX="8" refY="5" markerWidth="6" markerHeight="6" orient="auto-start-reverse">
      <path d="M 0 1 L 10 5 L 0 9 z" fill="#38BDF8"/>
    </marker>
  </defs>
  <rect width="1152" height="484" rx="18" fill="#131C31" stroke="#263449" stroke-width="1.5"/>
  <rect width="1152" height="484" rx="18" fill="url(#dots)"/>
  <circle cx="576" cy="242" r="210" fill="url(#coreGlow)"/>
  <!-- Concentric rings -->
  <circle cx="576" cy="242" r="168" fill="none" stroke="#38BDF8" stroke-opacity="0.18" stroke-dasharray="6 6"/>
  <!-- Connectors -->
  <path d="M 328 118 C 400 118, 412 204, 466 220" fill="none" stroke="#38BDF8" stroke-width="2" marker-end="url(#arr)"/>
  <path d="M 328 366 C 400 366, 412 280, 466 264" fill="none" stroke="#38BDF8" stroke-width="2" marker-end="url(#arr)"/>
  <path d="M 686 220 C 740 204, 752 118, 824 118" fill="none" stroke="#A3E635" stroke-width="2" marker-end="url(#arr)"/>
  <path d="M 686 264 C 740 280, 752 366, 824 366" fill="none" stroke="#A3E635" stroke-width="2" marker-end="url(#arr)"/>
  <!-- Central Core -->
  <rect x="466" y="168" width="220" height="148" rx="18" fill="url(#coreGrad)" stroke="#38BDF8" stroke-width="2"/>
  <rect x="536" y="192" width="80" height="22" rx="11" fill="#0F2540" stroke="#38BDF8" stroke-opacity="0.6"/>
  <text x="576" y="207" text-anchor="middle" fill="#7DD3FC" font-size="11" font-weight="700">CORE</text>
  <text x="576" y="250" text-anchor="middle" fill="#F8FAFC" font-size="22" font-weight="700">WasmGC Engine</text>
  <text x="576" y="278" text-anchor="middle" fill="#94A3B8" font-size="12">MoonBit · Typed Commands</text>
  <!-- Left/Right Satellite Nodes (adapt labels & add subtle icons) -->
  <rect x="64" y="62" width="264" height="112" rx="14" fill="#0B1120" stroke="#263449" stroke-width="1.5"/>
  <text x="90" y="102" fill="#38BDF8" font-size="12" font-weight="700">DOCX</text>
  <text x="90" y="130" fill="#F8FAFC" font-size="17" font-weight="700">排版与批注引擎</text>
  <text x="90" y="154" fill="#94A3B8" font-size="12">富文本 · 表格 · PDF 导出</text>
  <rect x="64" y="310" width="264" height="112" rx="14" fill="#0B1120" stroke="#263449" stroke-width="1.5"/>
  <text x="90" y="350" fill="#38BDF8" font-size="12" font-weight="700">XLSX</text>
  <text x="90" y="378" fill="#F8FAFC" font-size="17" font-weight="700">稀疏计算引擎</text>
  <text x="90" y="402" fill="#94A3B8" font-size="12">公式重算 · 动态数组 · 图表</text>
  <rect x="824" y="62" width="264" height="112" rx="14" fill="#0B1120" stroke="#263449" stroke-width="1.5"/>
  <text x="850" y="102" fill="#A3E635" font-size="12" font-weight="700">PPTX</text>
  <text x="850" y="130" fill="#F8FAFC" font-size="17" font-weight="700">幻灯片与图形</text>
  <text x="850" y="154" fill="#94A3B8" font-size="12">母版 · SVG · 图表 · 放映</text>
  <rect x="824" y="310" width="264" height="112" rx="14" fill="#0B1120" stroke="#263449" stroke-width="1.5"/>
  <text x="850" y="350" fill="#A3E635" font-size="12" font-weight="700">PDF</text>
  <text x="850" y="378" fill="#F8FAFC" font-size="17" font-weight="700">安全编辑与验签</text>
  <text x="850" y="402" fill="#94A3B8" font-size="12">表单 · 脱敏 · 数字签名</text>
</svg>
```

### Recipe B — macOS Terminal / Code Mockup (`660×468`)
**Indentation rule**: SVG collapses leading spaces in `<text>` unless you use **explicit `x` offsets** (`x="32"`, `x="48"`, `x="64"`) or `xml:space="preserve"`. Always indent nested code lines with explicit `x` coordinates!
```xml
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 660 468" font-family="PingFang SC, Hiragino Sans GB, Noto Sans SC, Liberation Sans, sans-serif">
  <defs>
    <linearGradient id="winBar" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0%" stop-color="#1E293B"/>
      <stop offset="100%" stop-color="#131C31"/>
    </linearGradient>
  </defs>
  <rect width="660" height="468" rx="16" fill="#0B1120" stroke="#263449" stroke-width="1.5"/>
  <rect width="660" height="44" rx="16" fill="url(#winBar)"/>
  <rect y="28" width="660" height="16" fill="#131C31"/>
  <line x1="0" y1="44" x2="660" y2="44" stroke="#263449" stroke-width="1"/>
  <circle cx="24" cy="22" r="6" fill="#F87171"/>
  <circle cx="44" cy="22" r="6" fill="#FBBF24"/>
  <circle cx="64" cy="22" r="6" fill="#A3E635"/>
  <text x="330" y="27" text-anchor="middle" fill="#94A3B8" font-size="12">quickstart.tsx — React 19</text>
  <!-- Code lines in monospace stack with explicit x indentation -->
  <g font-family="Menlo, Consolas, Liberation Mono, monospace" font-size="13.5">
    <text x="32" y="88" fill="#94A3B8">$ npm install --save-exact @wasmoffice/react</text>
    <text x="32" y="128" fill="#7DD3FC">import <tspan fill="#F8FAFC">{ DocxEditor }</tspan> from <tspan fill="#A3E635">"@wasmoffice/react/docx"</tspan>;</text>
    <text x="32" y="168" fill="#7DD3FC">export function <tspan fill="#F8FAFC">Editor({ bytes }) {</tspan></text>
    <text x="52" y="198" fill="#7DD3FC">return <tspan fill="#F8FAFC">(</tspan></text>
    <text x="72" y="228" fill="#F8FAFC">&lt;DocxEditor <tspan fill="#7DD3FC">document</tspan>={{ name, bytes }}</text>
    <text x="92" y="258" fill="#7DD3FC">theme=<tspan fill="#A3E635">"dark"</tspan> <tspan fill="#F8FAFC">/&gt;</tspan></text>
    <text x="52" y="288" fill="#F8FAFC">);</text>
    <text x="32" y="318" fill="#F8FAFC">}</text>
  </g>
  <!-- Output status pill panel -->
  <rect x="32" y="348" width="596" height="92" rx="12" fill="#0F2A1F" stroke="#14532D" stroke-width="1.2"/>
  <circle cx="58" cy="380" r="7" fill="#A3E635"/>
  <text x="76" y="385" fill="#86EFAC" font-size="14" font-weight="700">ZERO EXTERNAL RUNTIME · LOCAL EXECUTION</text>
  <text x="52" y="416" fill="#CBD5E1" font-size="13">Runs locally in Chrome/Chromium · 0 headless browsers · 0 servers</text>
</svg>
```

### Recipe C — Before / After Schematic Pair (`544×356` each)
- **Before**: 4 disconnected boxes (Browser, Upload API, LibreOffice Cluster, Cloud Storage) joined by red dashed bidirectional arrows (`#F87171`), crossing lines, and latency/upload warning badges.
- **After**: 1 clean rounded boundary (`#0F2540`, stroke `#38BDF8`), single `WasmGC Core` block inside, crisp green directional arrow (`#A3E635`), `"LOCAL ONLY · ZERO UPLOAD"` badge.

### Recipe D — Curved Trajectory / Roadmap (`1152×468`)
- Smooth cubic bezier curve `<path d="M 100 356 C 280 340, 440 280, 620 220 C 780 165, 920 120, 1052 96" .../>` with subtle gradient area fill underneath, 4 glowing milestone circles (`r="10"` + outer ring `r="20"` `opacity="0.22"`), vertical guide ticks, and clean callout boxes placed cleanly alternating above/below with zero overlap.

### Recipe E — Dark-Mode Data Chart SVG (`744×468`)
Use this on `midnight-signal` dark slides instead of a white native chart box:
```xml
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 744 468" font-family="PingFang SC, Hiragino Sans GB, Noto Sans SC, Liberation Sans, sans-serif">
  <defs>
    <linearGradient id="barBlue" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0%" stop-color="#7DD3FC"/>
      <stop offset="100%" stop-color="#0284C7"/>
    </linearGradient>
    <linearGradient id="barLime" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0%" stop-color="#BEF264"/>
      <stop offset="100%" stop-color="#65A30D"/>
    </linearGradient>
  </defs>
  <rect width="744" height="468" rx="16" fill="#131C31" stroke="#263449" stroke-width="1.5"/>
  <text x="36" y="44" fill="#F8FAFC" font-size="16" font-weight="700">Wasm Core Size (MiB)</text>
  <text x="708" y="44" text-anchor="end" fill="#94A3B8" font-size="12">vs 16 MiB Hard Budget</text>
  <!-- Horizontal gridlines (0..16 MiB mapped to y=396..92, 19px per MiB) -->
  <g stroke="#263449" stroke-width="1">
    <line x1="76" y1="396" x2="708" y2="396"/>
    <line x1="76" y1="320" x2="708" y2="320"/>
    <line x1="76" y1="244" x2="708" y2="244"/>
    <line x1="76" y1="168" x2="708" y2="168"/>
  </g>
  <!-- Dashed 16 MiB budget threshold -->
  <line x1="76" y1="92" x2="708" y2="92" stroke="#A3E635" stroke-width="1.8" stroke-dasharray="6 5"/>
  <rect x="576" y="70" width="132" height="22" rx="11" fill="#0F2A1F" stroke="#14532D"/>
  <text x="642" y="85" text-anchor="middle" fill="#86EFAC" font-size="11" font-weight="700">16 MiB BUDGET</text>
  <!-- Y-axis ticks -->
  <g fill="#94A3B8" font-size="12" text-anchor="end">
    <text x="62" y="400">0</text>
    <text x="62" y="324">4</text>
    <text x="62" y="248">8</text>
    <text x="62" y="172">12</text>
    <text x="62" y="96">16</text>
  </g>
  <!-- Bars: DOCX 5.20 (98.8px), XLSX 4.59 (87.2px), PPTX 5.01 (95.2px), PDF 8.57 (162.8px) -->
  <rect x="122" y="297" width="84" height="99" rx="8" fill="url(#barBlue)"/>
  <text x="164" y="285" text-anchor="middle" fill="#7DD3FC" font-size="14" font-weight="700">5.20</text>
  <text x="164" y="424" text-anchor="middle" fill="#CBD5E1" font-size="13" font-weight="600">docx.wasm</text>
  <rect x="272" y="309" width="84" height="87" rx="8" fill="url(#barBlue)"/>
  <text x="314" y="297" text-anchor="middle" fill="#7DD3FC" font-size="14" font-weight="700">4.59</text>
  <text x="314" y="424" text-anchor="middle" fill="#CBD5E1" font-size="13" font-weight="600">xlsx.wasm</text>
  <rect x="422" y="301" width="84" height="95" rx="8" fill="url(#barBlue)"/>
  <text x="464" y="289" text-anchor="middle" fill="#7DD3FC" font-size="14" font-weight="700">5.01</text>
  <text x="464" y="424" text-anchor="middle" fill="#CBD5E1" font-size="13" font-weight="600">pptx.wasm</text>
  <rect x="572" y="233" width="84" height="163" rx="8" fill="url(#barLime)"/>
  <text x="614" y="221" text-anchor="middle" fill="#BEF264" font-size="14" font-weight="700">8.57</text>
  <text x="614" y="424" text-anchor="middle" fill="#CBD5E1" font-size="13" font-weight="600">pdf.wasm</text>
</svg>
```

---

## 3. Native PPTX Charts (`type: "chart"` — Light-Canvas Themes)

All 16 OOXML chart kinds are supported natively:
`column`, `bar`, `stackedColumn`, `stackedBar`/`barStacked`, `percentStackedColumn`, `percentStackedBar`, `line`, `stackedLine`, `percentStackedLine`, `area`, `stackedArea`, `percentStackedArea`, `pie`, `doughnut`, `scatter`, `radar`.

```json
{
  "type": "chart",
  "id": "wasm_footprint_chart",
  "chart": "column",
  "x": 64,
  "y": 168,
  "w": 744,
  "h": 468,
  "title": "Wasm Core Size (MiB vs 16 MiB Budget)",
  "categories": ["docx.wasm", "xlsx.wasm", "pptx.wasm", "pdf.wasm"],
  "series": [
    { "name": "Actual (MiB)", "values": [5.2, 4.59, 5.01, 8.57] },
    { "name": "Budget (MiB)", "values": [16, 16, 16, 16] }
  ],
  "colors": ["#38BDF8", "#334155"],
  "legend": "top"
}
```

Use native `doughnut` for part-to-whole shares (`"holeSizePct": 60`, max 5 slices). Never hand-draw plain rectangle bars instead of a chart.

---

## 4. Native PPTX Tables (`type: "table"`)

```json
{
  "type": "table",
  "id": "release_matrix",
  "x": 64,
  "y": 168,
  "w": 1152,
  "h": 388,
  "colWidths": [220, 420, 320, 192],
  "rowHeights": [56, 66, 66, 66, 66, 68],
  "headerFill": "surfaceAlt",
  "headerColor": "text",
  "stripeFill": "surface",
  "border": { "color": "border", "widthPt": 0.75 },
  "sizePt": 12.5,
  "rows": [
    ["Track", "Key Capability", "Scope", "Status"],
    ["Collaboration", "CRDT + WOCB v1", "Multi-user sync", "npm 0.0.4"],
    ["Importers", "23 external formats", "5 on-demand importers", "npm 0.0.4"]
  ]
}
```

---

## 5. Prominent Semantic Icons (`type: "icon"`)

1. Search with `wasmoffice_resources({ action: "find", query: "wasm kernel", registry: "kubai", limit: 8 })`.
2. Render at **visual scale** (`52–64px` on KPI / closing / open-column slides, `44px` inside compact split rows — never `20px` corner dots):

```json
{
  "type": "icon",
  "id": "kpi_1_icon",
  "icon": "kubai:cpu",
  "x": 64,
  "y": 224,
  "w": 56,
  "h": 56,
  "color": "accent",
  "badgeFill": "infoBg",
  "badgeRadiusPx": 14,
  "badgePadding": 11
}
```

- Pick **one** registry (`kubai`, `kubai-soft`, or `outline`) across the entire deck (for example `kubai:cpu`, `kubai:chart-bar`, `kubai:shield-check`).
- Avoid reusing the exact same icon on sibling cards on the same slide.
