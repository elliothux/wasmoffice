/**
 * Deck-level style model, built-in editorial theme presets, color normalization,
 * WCAG contrast calculation, and bundled font aliasing.
 */

export type DeckTextAlign = "left" | "center" | "right" | "justify";

export interface DeckTextStyle {
  sizePt?: number;
  bold?: boolean;
  italic?: boolean;
  /** Named color from `DeckStyle.colors`, or `#RGB`/`#RGBA`/`#RRGGBB`/`#RRGGBBAA`. */
  color?: string;
  /** Named slot from `DeckStyle.fonts`, or a font family name. */
  font?: string;
  spacingPt?: number;
  align?: DeckTextAlign;
  lineSpacingPct?: number;
}

export interface DeckGradientStop {
  position: number;
  color: string;
  opacity?: number;
}

export type DeckGradient =
  | {
      kind: "linear";
      stops: readonly DeckGradientStop[];
      angle?: number;
      scaled?: boolean;
    }
  | {
      kind: "radial";
      stops: readonly DeckGradientStop[];
    };

export interface DeckBoxStroke {
  color: string;
  widthPt: number;
  dash?:
    | "solid"
    | "dash"
    | "dashDot"
    | "dot"
    | "lgDash"
    | "lgDashDot"
    | "lgDashDotDot"
    | "sysDash"
    | "sysDashDot"
    | "sysDashDotDot"
    | "sysDot";
}

export interface DeckBoxStyle {
  fill?: string;
  gradient?: DeckGradient;
  stroke?: DeckBoxStroke;
  radiusPx?: number;
  paddingPx?: number | readonly [number, number, number, number];
  gapPx?: number;
  opacity?: number;
}

export interface DeckMargins {
  top: number;
  right: number;
  bottom: number;
  left: number;
}

export interface DeckStyle {
  v: 1;
  name: string;
  /** Named `#RRGGBB` / `#RRGGBBAA` color tokens. */
  colors: Record<string, string>;
  /** Page-type backgrounds (e.g., `cover`, `section`, `closing`) overriding `colors.background`. */
  backgrounds: Record<string, string>;
  /** Named font slots (e.g., `title`, `body`, `mono`, `display`). */
  fonts: Record<string, string>;
  /** Named text styles referenced by `element.style`. */
  text: Record<string, DeckTextStyle>;
  /** Named container/card box styles referenced by `element.boxStyle`. */
  boxes: Record<string, DeckBoxStyle>;
  /** Default slide content margins in design px (default canvas `1280 × 720`). */
  margins: DeckMargins;
  /** Concise design language guidance (mood, composition rules, contrast intent). */
  language: string;
}

export interface ParsedHexColor {
  /** Uppercase 6-digit hex WITHOUT leading `#`, matching PPTX command payloads. */
  hex6: string;
  /** Alpha opacity in `[0, 1]`. */
  opacity: number;
}

/** Default slide canvas size in design px (`1280 × 720` px == `960 × 540` pt at 96 dpi). */
export const DEFAULT_DECK_SIZE_PX: readonly [number, number] = [1280, 720];

/** Exact px-to-pt conversion factor (`72 / 96 = 0.75`). */
export const PX_TO_PT = 0.75;

/** Largest allowed text size in points (one word across a 1280 px slide). */
export const MAX_TEXT_PT = 400;

export const BUNDLED_FONTS = [
  "Liberation Sans",
  "Noto Sans SC",
  "DejaVu Math TeX Gyre",
] as const;

const STYLE_NAME_RE = /^[a-z][a-zA-Z0-9_-]{0,31}$/;
const HEX_COLOR_RE =
  /^#?(?:([0-9a-f]{3})([0-9a-f])?|([0-9a-f]{6})([0-9a-f]{2})?)$/i;
const CJK_RE =
  /[\u2E80-\u2EFF\u3000-\u303F\u3040-\u30FF\u31C0-\u31EF\u3400-\u4DBF\u4E00-\u9FFF\uF900-\uFAFF\uFF00-\uFFEF]/;

const LATIN_FONT_ALIASES = new Set([
  "inter",
  "helvetica",
  "helvetica neue",
  "arial",
  "segoe ui",
  "roboto",
  "system-ui",
  "sans-serif",
  "geist",
  "sf pro",
  "sf pro display",
  "sf pro text",
  "liberation sans",
  "calibri",
  "open sans",
  "lato",
  "montserrat",
  "source sans pro",
  "source sans 3",
]);

const CJK_FONT_ALIASES = new Set([
  "pingfang sc",
  "microsoft yahei",
  "source han sans sc",
  "noto sans cjk sc",
  "noto sans sc",
  "hiragino sans gb",
  "simhei",
  "simsun",
  "dengxian",
  "heiti sc",
  "songti sc",
]);

const MATH_FONT_ALIASES = new Set([
  "dejavu math tex gyre",
  "dejavu math",
  "cambria math",
  "stix",
  "stix two math",
  "latin modern math",
]);

/**
 * Parses `#RGB`, `#RGBA`, `#RRGGBB`, `#RRGGBBAA` (or bare hex) into a
 * 6-digit uppercase hex string without `#` and an opacity in `[0, 1]`.
 */
export function parseHexColor(input: string): ParsedHexColor | null {
  const trimmed = input.trim();
  const match = HEX_COLOR_RE.exec(trimmed);
  if (!match) return null;
  const shortRgb = match[1];
  const shortAlpha = match[2];
  const fullRgb = match[3];
  const fullAlpha = match[4];
  if (shortRgb !== undefined) {
    const r = shortRgb.charAt(0);
    const g = shortRgb.charAt(1);
    const b = shortRgb.charAt(2);
    const hex6 = `${r}${r}${g}${g}${b}${b}`.toUpperCase();
    const opacity =
      shortAlpha !== undefined
        ? Number.parseInt(`${shortAlpha}${shortAlpha}`, 16) / 255
        : 1;
    return { hex6, opacity };
  }
  if (fullRgb !== undefined) {
    const hex6 = fullRgb.toUpperCase();
    const opacity =
      fullAlpha !== undefined ? Number.parseInt(fullAlpha, 16) / 255 : 1;
    return { hex6, opacity };
  }
  return null;
}

/** Returns true when `text` contains CJK, Kana, or fullwidth punctuation code units. */
export function containsCjk(text: string): boolean {
  return CJK_RE.test(text);
}

/**
 * Maps common font families and system aliases to the exact fonts bundled in
 * `packages/wasm/dist/fonts/` so layout measurement and rendering match.
 */
export function resolveFontFamily(name: string, hasCjk = false): string {
  const trimmed = name.trim();
  const primary =
    trimmed
      .split(",")[0]
      ?.replace(/^["']|["']$/g, "")
      .trim() ?? "";
  const lower = primary.toLowerCase();
  if (MATH_FONT_ALIASES.has(lower)) return "DejaVu Math TeX Gyre";
  if (CJK_FONT_ALIASES.has(lower)) return "Noto Sans SC";
  if (hasCjk) return "Noto Sans SC";
  if (!lower || LATIN_FONT_ALIASES.has(lower)) return "Liberation Sans";
  return primary;
}

function srgbChannelToLinear(channel255: number): number {
  const s = channel255 / 255;
  return s <= 0.03928 ? s / 12.92 : ((s + 0.055) / 1.055) ** 2.4;
}

function relativeLuminance(hex6: string): number {
  const r = Number.parseInt(hex6.slice(0, 2), 16);
  const g = Number.parseInt(hex6.slice(2, 4), 16);
  const b = Number.parseInt(hex6.slice(4, 6), 16);
  return (
    0.2126 * srgbChannelToLinear(r) +
    0.7152 * srgbChannelToLinear(g) +
    0.0722 * srgbChannelToLinear(b)
  );
}

/** Computes WCAG 2.1 contrast ratio (`1.0` to `21.0`) between two hex colors. */
export function contrastRatio(fgHex: string, bgHex: string): number {
  const fg = parseHexColor(fgHex);
  const bg = parseHexColor(bgHex);
  if (!fg || !bg) return 1;
  const l1 = relativeLuminance(fg.hex6);
  const l2 = relativeLuminance(bg.hex6);
  const lighter = Math.max(l1, l2);
  const darker = Math.min(l1, l2);
  return (lighter + 0.05) / (darker + 0.05);
}

const DEFAULT_MARGINS: DeckMargins = {
  top: 48,
  right: 64,
  bottom: 48,
  left: 64,
};

function makeStandardTextStyles(
  ink: string,
  muted: string,
  accent: string,
  inverseInk: string,
): Record<string, DeckTextStyle> {
  return {
    eyebrow: {
      font: "display",
      sizePt: 10,
      bold: true,
      color: accent,
      spacingPt: 1.5,
      lineSpacingPct: 110,
    },
    title: {
      font: "title",
      sizePt: 26,
      bold: true,
      color: ink,
      lineSpacingPct: 115,
    },
    hero: {
      font: "display",
      sizePt: 46,
      bold: true,
      color: ink,
      lineSpacingPct: 108,
    },
    subtitle: {
      font: "body",
      sizePt: 15,
      color: muted,
      lineSpacingPct: 130,
    },
    heading: {
      font: "title",
      sizePt: 16,
      bold: true,
      color: ink,
      lineSpacingPct: 120,
    },
    body: {
      font: "body",
      sizePt: 12.5,
      color: ink,
      lineSpacingPct: 135,
    },
    caption: {
      font: "body",
      sizePt: 9.5,
      color: muted,
      lineSpacingPct: 125,
    },
    kpi: {
      font: "display",
      sizePt: 34,
      bold: true,
      color: ink,
      lineSpacingPct: 105,
    },
    kpiLabel: {
      font: "body",
      sizePt: 10.5,
      color: muted,
      lineSpacingPct: 120,
    },
    badge: {
      font: "body",
      sizePt: 9.5,
      bold: true,
      color: inverseInk,
      align: "center",
      lineSpacingPct: 100,
    },
    quote: {
      font: "title",
      sizePt: 22,
      italic: true,
      color: ink,
      lineSpacingPct: 135,
    },
  };
}

export const DECK_STYLE_PRESETS: Record<string, DeckStyle> = {
  "editorial-lime": {
    v: 1,
    name: "editorial-lime",
    colors: {
      background: "#FFFFFF",
      surface: "#F4F4F5",
      surfaceAlt: "#0A0A0A",
      border: "#E4E4E7",
      text: "#0A0A0A",
      muted: "#6B7280",
      inverseText: "#FFFFFF",
      primary: "#0A0A0A",
      accent: "#B6F028",
      accentLight: "#B6F028",
      accentInk: "#0A0A0A",
      accent2: "#16A34A",
      positive: "#16A34A",
      positiveBg: "#ECFDF5",
      positiveBorder: "#A7F3D0",
      positiveText: "#047857",
      infoBg: "#EFF6FF",
      infoBorder: "#BFDBFE",
      infoText: "#1D4ED8",
      decorStroke: "#3F3F46",
      danger: "#DC2626",
    },
    backgrounds: {
      cover: "#0A0A0A",
      section: "#0A0A0A",
      closing: "#0A0A0A",
    },
    fonts: {
      display: "Liberation Sans",
      title: "Liberation Sans",
      body: "Liberation Sans",
      cjk: "Noto Sans SC",
      math: "DejaVu Math TeX Gyre",
    },
    text: {
      ...makeStandardTextStyles("#0A0A0A", "#6B7280", "#0A0A0A", "#0A0A0A"),
      hero: {
        font: "display",
        sizePt: 48,
        bold: true,
        color: "#FFFFFF",
        lineSpacingPct: 106,
      },
      eyebrow: {
        font: "display",
        sizePt: 10,
        bold: true,
        color: "#B6F028",
        spacingPt: 1.8,
        lineSpacingPct: 110,
      },
    },
    boxes: {
      card: {
        fill: "surface",
        stroke: { color: "border", widthPt: 0.75 },
        radiusPx: 14,
        paddingPx: 20,
      },
      cardAccent: {
        fill: "accent",
        radiusPx: 14,
        paddingPx: 20,
      },
      cardDark: {
        fill: "surfaceAlt",
        radiusPx: 14,
        paddingPx: 20,
      },
      pill: {
        fill: "accent",
        radiusPx: 999,
        paddingPx: [6, 14, 6, 14],
      },
    },
    margins: DEFAULT_MARGINS,
    language:
      "High-contrast editorial aesthetic: crisp white content slides, obsidian hero covers and focal cards, restrained electric lime accents for key numbers and callouts, sharp geometric hierarchy, generous negative space.",
  },
  "executive-navy": {
    v: 1,
    name: "executive-navy",
    colors: {
      background: "#F8FAFC",
      surface: "#FFFFFF",
      surfaceAlt: "#0F172A",
      border: "#CBD5E1",
      text: "#0F172A",
      muted: "#475569",
      inverseText: "#FFFFFF",
      primary: "#0F172A",
      accent: "#2563EB",
      accentLight: "#93C5FD",
      accentInk: "#FFFFFF",
      accent2: "#059669",
      positive: "#059669",
      positiveBg: "#ECFDF5",
      positiveBorder: "#A7F3D0",
      positiveText: "#047857",
      infoBg: "#EFF6FF",
      infoBorder: "#BFDBFE",
      infoText: "#1D4ED8",
      decorStroke: "#334155",
      danger: "#DC2626",
    },
    backgrounds: {
      cover: "#0F172A",
      section: "#0F172A",
      closing: "#0F172A",
    },
    fonts: {
      display: "Liberation Sans",
      title: "Liberation Sans",
      body: "Liberation Sans",
      cjk: "Noto Sans SC",
      math: "DejaVu Math TeX Gyre",
    },
    text: makeStandardTextStyles("#0F172A", "#475569", "#2563EB", "#FFFFFF"),
    boxes: {
      card: {
        fill: "surface",
        stroke: { color: "border", widthPt: 0.75 },
        radiusPx: 10,
        paddingPx: 20,
      },
      cardAccent: {
        fill: "accent",
        radiusPx: 10,
        paddingPx: 20,
      },
      cardDark: {
        fill: "surfaceAlt",
        radiusPx: 10,
        paddingPx: 20,
      },
      pill: {
        fill: "accent",
        radiusPx: 999,
        paddingPx: [6, 14, 6, 14],
      },
    },
    margins: DEFAULT_MARGINS,
    language:
      "Authoritative boardroom aesthetic: deep navy anchor slides, clean cool-slate canvas, crisp white bordered cards, cobalt blue primary accents, emerald positive deltas, disciplined alignment.",
  },
  "warm-editorial": {
    v: 1,
    name: "warm-editorial",
    colors: {
      background: "#FAF7F2",
      surface: "#EFEAE2",
      surfaceAlt: "#1C1917",
      border: "#D6CFC4",
      text: "#1C1917",
      muted: "#57534E",
      inverseText: "#FAF7F2",
      primary: "#1C1917",
      accent: "#C2410C",
      accentLight: "#FDBA74",
      accentInk: "#FFFFFF",
      accent2: "#15803D",
      positive: "#15803D",
      positiveBg: "#ECFDF5",
      positiveBorder: "#A7F3D0",
      positiveText: "#047857",
      infoBg: "#EFF6FF",
      infoBorder: "#BFDBFE",
      infoText: "#1D4ED8",
      decorStroke: "#44403C",
      danger: "#B91C1C",
    },
    backgrounds: {
      cover: "#1C1917",
      section: "#EFEAE2",
      closing: "#1C1917",
    },
    fonts: {
      display: "Liberation Sans",
      title: "Liberation Sans",
      body: "Liberation Sans",
      cjk: "Noto Sans SC",
      math: "DejaVu Math TeX Gyre",
    },
    text: makeStandardTextStyles("#1C1917", "#57534E", "#C2410C", "#FAF7F2"),
    boxes: {
      card: {
        fill: "surface",
        stroke: { color: "border", widthPt: 0.75 },
        radiusPx: 12,
        paddingPx: 22,
      },
      cardAccent: {
        fill: "accent",
        radiusPx: 12,
        paddingPx: 22,
      },
      cardDark: {
        fill: "surfaceAlt",
        radiusPx: 12,
        paddingPx: 22,
      },
      pill: {
        fill: "accent",
        radiusPx: 999,
        paddingPx: [6, 14, 6, 14],
      },
    },
    margins: DEFAULT_MARGINS,
    language:
      "Warm magazine editorial tone: ivory paper background, espresso ink, sand cards with delicate rules, terracotta accents for narrative highlights and numbers.",
  },
  "midnight-signal": {
    v: 1,
    name: "midnight-signal",
    colors: {
      background: "#0B1120",
      surface: "#131C31",
      surfaceAlt: "#1E293B",
      border: "#263449",
      text: "#F8FAFC",
      muted: "#94A3B8",
      inverseText: "#0B1120",
      primary: "#38BDF8",
      accent: "#38BDF8",
      accentLight: "#7DD3FC",
      accentInk: "#0B1120",
      accent2: "#A3E635",
      positive: "#A3E635",
      positiveBg: "#0F2A1F",
      positiveBorder: "#14532D",
      positiveText: "#86EFAC",
      infoBg: "#0F2540",
      infoBorder: "#1E3A8A",
      infoText: "#93C5FD",
      decorStroke: "#334155",
      danger: "#F87171",
    },
    backgrounds: {
      cover: "#0B1120",
      section: "#131C31",
      closing: "#0B1120",
    },
    fonts: {
      display: "Liberation Sans",
      title: "Liberation Sans",
      body: "Liberation Sans",
      cjk: "Noto Sans SC",
      math: "DejaVu Math TeX Gyre",
    },
    text: makeStandardTextStyles("#F8FAFC", "#94A3B8", "#38BDF8", "#0B1120"),
    boxes: {
      card: {
        fill: "surface",
        stroke: { color: "border", widthPt: 0.75 },
        radiusPx: 12,
        paddingPx: 20,
      },
      cardAccent: {
        fill: "accent",
        radiusPx: 12,
        paddingPx: 20,
      },
      cardDark: {
        fill: "surfaceAlt",
        radiusPx: 12,
        paddingPx: 20,
      },
      pill: {
        fill: "accent2",
        radiusPx: 999,
        paddingPx: [6, 14, 6, 14],
      },
    },
    margins: DEFAULT_MARGINS,
    language:
      "Dark technical keynote style: deep midnight canvas, elevated slate cards, sky-blue primary signal color, lime secondary highlight, high luminance contrast for all body text.",
  },
  "clean-slate": {
    v: 1,
    name: "clean-slate",
    colors: {
      background: "#FFFFFF",
      surface: "#F4F4F5",
      surfaceAlt: "#18181B",
      border: "#E4E4E7",
      text: "#18181B",
      muted: "#71717A",
      inverseText: "#FFFFFF",
      primary: "#18181B",
      accent: "#4F46E5",
      accentLight: "#A5B4FC",
      accentInk: "#FFFFFF",
      accent2: "#10B981",
      positive: "#10B981",
      positiveBg: "#ECFDF5",
      positiveBorder: "#A7F3D0",
      positiveText: "#047857",
      infoBg: "#EFF6FF",
      infoBorder: "#BFDBFE",
      infoText: "#1D4ED8",
      decorStroke: "#3F3F46",
      danger: "#EF4444",
    },
    backgrounds: {
      cover: "#18181B",
      section: "#F4F4F5",
      closing: "#18181B",
    },
    fonts: {
      display: "Liberation Sans",
      title: "Liberation Sans",
      body: "Liberation Sans",
      cjk: "Noto Sans SC",
      math: "DejaVu Math TeX Gyre",
    },
    text: makeStandardTextStyles("#18181B", "#71717A", "#4F46E5", "#FFFFFF"),
    boxes: {
      card: {
        fill: "surface",
        stroke: { color: "border", widthPt: 0.75 },
        radiusPx: 12,
        paddingPx: 20,
      },
      cardAccent: {
        fill: "accent",
        radiusPx: 12,
        paddingPx: 20,
      },
      cardDark: {
        fill: "surfaceAlt",
        radiusPx: 12,
        paddingPx: 20,
      },
      pill: {
        fill: "accent",
        radiusPx: 999,
        paddingPx: [6, 14, 6, 14],
      },
    },
    margins: DEFAULT_MARGINS,
    language:
      "Modern minimalist product aesthetic: pure white canvas, zinc typography, subtle neutral surfaces, focused indigo accents, airy spacing.",
  },
};

function normalizeNamedColors(
  raw: Record<string, string>,
  label: string,
): Record<string, string> {
  const out: Record<string, string> = {};
  for (const [key, value] of Object.entries(raw)) {
    if (!STYLE_NAME_RE.test(key)) {
      throw new Error(`Invalid ${label} token name "${key}"`);
    }
    const parsed = parseHexColor(value);
    if (!parsed) {
      throw new Error(`Invalid hex color "${value}" for ${label}.${key}`);
    }
    out[key] = value.trim().startsWith("#")
      ? value.trim().toUpperCase()
      : `#${parsed.hex6}`;
  }
  return out;
}

function cloneTextStyleMap(
  source: Record<string, DeckTextStyle>,
): Record<string, DeckTextStyle> {
  const out: Record<string, DeckTextStyle> = {};
  for (const [k, v] of Object.entries(source)) {
    out[k] = { ...v };
  }
  return out;
}

function cloneBoxStyleMap(
  source: Record<string, DeckBoxStyle>,
): Record<string, DeckBoxStyle> {
  const out: Record<string, DeckBoxStyle> = {};
  for (const [k, v] of Object.entries(source)) {
    const next: DeckBoxStyle = { ...v };
    if (v.stroke) next.stroke = { ...v.stroke };
    if (v.gradient) {
      next.gradient =
        v.gradient.kind === "linear"
          ? {
              ...v.gradient,
              stops: v.gradient.stops.map((s) => ({ ...s })),
            }
          : {
              kind: "radial",
              stops: v.gradient.stops.map((s) => ({ ...s })),
            };
    }
    out[k] = next;
  }
  return out;
}

/**
 * Resolves and validates a `DeckStyle` from a preset name, partial override, or
 * full `DeckStyle` object. Throws a clear `Error` on missing required tokens
 * or invalid hex colors.
 */
export function resolveDeckStyle(
  input?: string | Partial<DeckStyle> | DeckStyle,
): DeckStyle {
  if (typeof input === "string") {
    const preset = DECK_STYLE_PRESETS[input.trim()];
    if (!preset) {
      const names = Object.keys(DECK_STYLE_PRESETS).join(", ");
      throw new Error(
        `Unknown deck style preset "${input}". Available presets: ${names}`,
      );
    }
    return {
      v: 1,
      name: preset.name,
      colors: { ...preset.colors },
      backgrounds: { ...preset.backgrounds },
      fonts: { ...preset.fonts },
      text: cloneTextStyleMap(preset.text),
      boxes: cloneBoxStyleMap(preset.boxes),
      margins: { ...preset.margins },
      language: preset.language,
    };
  }

  const baseName =
    input?.name && input.name in DECK_STYLE_PRESETS
      ? input.name
      : "editorial-lime";
  const base = DECK_STYLE_PRESETS[baseName]!;

  if (input === undefined) {
    return resolveDeckStyle(baseName);
  }
  if (input.v !== undefined && input.v !== 1) {
    throw new Error(`Unsupported DeckStyle version "${String(input.v)}"`);
  }

  const mergedColors = normalizeNamedColors(
    { ...base.colors, ...input.colors },
    "colors",
  );
  if (!mergedColors.background || !mergedColors.text) {
    throw new Error(
      'DeckStyle "colors" requires both "background" and "text" hex colors',
    );
  }
  const mergedBackgrounds = normalizeNamedColors(
    { ...base.backgrounds, ...input.backgrounds },
    "backgrounds",
  );
  const mergedFonts: Record<string, string> = {
    ...base.fonts,
    ...input.fonts,
  };
  if (!mergedFonts.body?.trim()) {
    throw new Error('DeckStyle "fonts" requires a non-empty "body" font');
  }
  for (const [slot, family] of Object.entries(mergedFonts)) {
    if (!STYLE_NAME_RE.test(slot) || !family.trim()) {
      throw new Error(`Invalid font slot "${slot}"`);
    }
    mergedFonts[slot] = resolveFontFamily(family);
  }
  const mergedText = cloneTextStyleMap({
    ...base.text,
    ...input.text,
  });
  if (Object.keys(mergedText).length === 0) {
    throw new Error('DeckStyle "text" requires at least one named text style');
  }
  const mergedBoxes = cloneBoxStyleMap({
    ...base.boxes,
    ...input.boxes,
  });
  const margins: DeckMargins = {
    top: input.margins?.top ?? base.margins.top,
    right: input.margins?.right ?? base.margins.right,
    bottom: input.margins?.bottom ?? base.margins.bottom,
    left: input.margins?.left ?? base.margins.left,
  };
  for (const [side, value] of Object.entries(margins)) {
    if (!Number.isFinite(value) || value < 0 || value > 240) {
      throw new Error(`Invalid margin "${side}": ${String(value)}`);
    }
  }
  return {
    v: 1,
    name: input.name?.trim() || base.name,
    colors: mergedColors,
    backgrounds: mergedBackgrounds,
    fonts: mergedFonts,
    text: mergedText,
    boxes: mergedBoxes,
    margins,
    language:
      input.language !== undefined ? input.language.trim() : base.language,
  };
}
