# Slide Design System (`1280 × 720` px)

Every slide in a deck inherits one locked `DeckStyle` defining canvas geometry, typography roles, card radii, spacing, and `#RRGGBB` color tokens. Never introduce off-palette hex values or ad-hoc font sizes inside a single slide.

## 1. Canvas, chrome, and spacing grid

| Constant | Value | Notes |
| --- | --- | --- |
| Canvas | `1280 × 720` px | `960 × 540` pt (`pt = px × 0.75`), top-left origin |
| Default margins | `64` px H / `48` px V | Safe content width `1152` px (`x: 64..1216`) |
| Column grid | `12` columns | `24` px gutter (4-col / dense) or `32` px gutter (2–3-col / split) |
| 2-column width | `560` px each | `64..624` and `656..1216` (`32` px gutter) |
| 3-column width | `362` px each | `64..426`, `459..821`, `854..1216` (`33` px gutter) |
| 4-column width | `270` px each | `64..334`, `358..628`, `652..922`, `946..1216` (`24` px gutter) |
| Content header chrome | `y: 36..162` px | Hairline `y: 36`, kicker `y: 48` (`10pt` bold), display headline `y: 72` (`28–32pt` bold), **1-line synthesis subtitle** `y: 120` (`13–14pt` muted), optional top-right briefing tag (`11pt` muted at `x: 920..1216, y: 48`), body begins `y: 168` |
| Cover header / footer | `y: 44` / `y: 656` px | Top hairline `y: 44`, footer hairline `y: 656`, metadata row `y: 668..692` |
| Content footer chrome | `y: 668..698` px | Hairline rule `y: 668`, footer title left (`x: 64`), `N / total` right (`x: 1120..1216`) |
| Card padding | `24–32` px | Keep `>= 16` px gap between sibling cards and text boxes |
| Hairline stroke | `1` px | Use `border` token (`#E2E8F0` / `#CBD5E1` for chart gridlines & dividers) |

## 2. Explicit corner radii and micro-accents

Always declare an explicit `radius` on every `roundRect` — never rely on OOXML defaults on large cards.

| Component | Radius (px) | Micro-accent convention |
| --- | --- | --- |
| Content, KPI, insight & action cards | `12` | `1px` `border` stroke on clean light canvas (`surface` fill) |
| Dark takeaway banner & number badges | `10` | `4px`-wide vertical accent stripe on left edge of dark banners |
| Tinted pill delta badges & status tags | `14` | `1px` tinted border matching fill family (see semantic badges below) |
| Composite chart bars | `4` | Soft-tinted bar body + solid `5px` top accent cap strip |
| KPI card focal micro-bar | `2` | `36×4 px` solid accent horizontal bar at card top-left |

### Tinted pill delta badges (high-contrast presets)

| Semantic role | Fill | Stroke (`1px`) | Text (bold `11pt`) | Use |
| --- | --- | --- | --- | --- |
| Positive growth / win | `#ECFDF5` | `#A7F3D0` | `#047857` | Verified YoY/QoQ gains, winning metric |
| Neutral / ratio / info | `#EFF6FF` | `#BFDBFE` | `#1D4ED8` | Share, multiple, baseline status |
| Risk / decline | `#FEF2F2` | `#FECACA` | `#B91C1C` | Verified regression or alert only |

## 3. Typography scale

Bundled fonts: **`Liberation Sans`** (Latin, numerals, symbols), **`Noto Sans SC`** (Simplified Chinese), and **`DejaVu Math TeX Gyre`** (math). Pass weights via `bold: true` — never embed weight names in the font family string.

| Role | Size (pt) | Size (px) | Weight / Case | Line Spacing | Typical Use |
| --- | --- | --- | --- | --- | --- |
| `coverTitle` | `44–52` pt | `59–69` px | Bold, title case | `108%–115%` | Cover hero headline (max 2–3 lines) |
| `kpi` | `42–48` pt | `56–64` px | Bold, tabular figures | `105%–112%` | Primary KPI card number (pair with unit) |
| `displayTitle` | `28–32` pt | `37–43` px | Bold, sentence case | `115%–120%` | Content slide action headline (max 1–2 lines) |
| `sectionTitle` | `22–28` pt | `29–37` px | Bold | `115%–125%` | Divider statement or insight panel headline |
| `cardTitle` | `15–18` pt | `20–24` px | Bold | `120%–130%` | Card title, action title, comparison header |
| `subtitle` | `13–14` pt | `17–19` px | Regular, muted | `125%–135%` | 1-line synthesis subtitle beneath content headline (`16–18pt` on cover) |
| `body` | `12–13.5` pt | `16–18` px | Regular | `130%–140%` | Concise prose, action descriptions, table cells |
| `badgeNum` | `20` pt | `27` px | Bold, centered | `100%` | Rounded-square `"01"`..`"04"` action badge |
| `kicker` | `10` pt | `13` px | Bold, UPPERCASE, tracked (`+1.5pt`) | `120%` | Section/source eyebrow above headline |
| `caption` | `9.5–11` pt | `13–15` px | Regular, muted | `125%–130%` | Footnotes, briefing tags, axis ticks, footer metadata, `N / total` |

Height rule for manually placed text boxes: `boxHeight >= lines × sizePt × 1.8` px (plus top/bottom padding). Width estimate per character: Latin `sizePt × 0.7` px, CJK `sizePt × 1.35` px.

## 4. Five curated editorial palettes

Exact machine-readable tokens live in [`../assets/themes.json`](../assets/themes.json) and match `DECK_STYLE_PRESETS` in `@wasmoffice/agent-core/deck`. Each palette keeps a strict 3-color editorial core (`background` + `text`/`surfaceAlt` + `accent`) plus derived neutral, inverse, and semantic data colors (`accent2`, `danger`).

| Preset ID | Mood & best fit | Canvas (`background`) | Text (`text`) | Primary Accent (`accent`) | Dark Panel (`surfaceAlt`) | Cover / Closing (`backgrounds`) |
| --- | --- | --- | --- | --- | --- | --- |
| `editorial-lime` | High-conviction tech / product / strategy decks | `#FFFFFF` | `#0A0A0A` | `#B6F028` | `#0A0A0A` | `#0A0A0A` |
| `executive-navy` | Board reviews, enterprise finance, quarterly ops | `#F8FAFC` | `#0F172A` | `#2563EB` | `#0F172A` | `#0F172A` |
| `warm-editorial` | Brand narratives, design/culture, consulting | `#FAF7F2` | `#1C1917` | `#C2410C` | `#1C1917` | `#1C1917` (`section`: `#EFEAE2`) |
| `midnight-signal` | Developer keynotes, AI/infra briefings (dark deck) | `#0B1120` | `#F8FAFC` | `#38BDF8` | `#1E293B` | `#0B1120` (`section`: `#131C31`) |
| `clean-slate` | Modern minimalist product / engineering specs | `#FFFFFF` | `#18181B` | `#4F46E5` | `#18181B` | `#18181B` (`section`: `#F4F4F5`) |

## 5. Contrast and dark-surface pairing rules

- **Body text, captions, pill labels, axis ticks, footer metadata**: WCAG contrast ratio `>= 4.5:1` against the immediate background.
- **Display titles (`>= 18pt` or bold `>= 14pt`) and large KPIs**: WCAG contrast ratio `>= 3.0:1`.
- **Dark navy (`#0F172A`) kickers & accents**: NEVER place `#2563EB` text on `#0F172A` (low contrast ~2.5:1). Use `#93C5FD`, `#60A5FA`, or `#E2E8F0` for kickers/highlights on `#0F172A` covers and dark banners.
- **High-luminance lime (`#B6F028`)**: use as a **fill/highlight with `#0A0A0A` text** (`accentInk: "#0A0A0A"`) or directly as text on `#0A0A0A` dark panels — never set `#B6F028` text on `#FFFFFF`.
- **Dark panels (`surfaceAlt`)**: always pair with `inverseText` (and high-contrast light neutrals like `#CBD5E1`/`#94A3B8`) — never reuse dark-on-light `muted` values that fail contrast on dark surfaces.
- **Positive/negative semantic colors (`accent2`, `danger`)**: reserve strictly for deltas, winning comparisons, and trend callouts — never decorative card fills.
