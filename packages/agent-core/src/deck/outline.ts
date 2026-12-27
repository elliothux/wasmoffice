/**
 * Deck outline schema, 12 layout archetypes, placeholder detection, and
 * structural diversity validation.
 */

export type DeckPageType = "cover" | "content" | "data" | "section" | "closing";

export interface LayoutArchetype {
  id: string;
  name: string;
  description: string;
  recommendedTypes: readonly DeckPageType[];
  minElements: number;
}

export const LAYOUT_ARCHETYPES: readonly LayoutArchetype[] = [
  {
    id: "cover_typography_hero",
    name: "Cover Typography Hero",
    description:
      "Oversized display title, eyebrow label, concise hook subtitle, and bold geometric accent.",
    recommendedTypes: ["cover"],
    minElements: 3,
  },
  {
    id: "executive_kpi_cards",
    name: "Executive KPI Cards",
    description:
      "Row of 3–4 bold metric cards with delta badges paired with a crisp synthesis takeaway.",
    recommendedTypes: ["content", "data"],
    minElements: 4,
  },
  {
    id: "split_comparison",
    name: "Split Comparison",
    description:
      "Side-by-side two-column contrast cards (e.g., Before vs After, Option A vs Option B).",
    recommendedTypes: ["content"],
    minElements: 4,
  },
  {
    id: "process_steps",
    name: "Process Steps",
    description:
      "Sequential numbered horizontal cards connected by directional arrows or chevrons.",
    recommendedTypes: ["content"],
    minElements: 4,
  },
  {
    id: "hub_and_spoke",
    name: "Hub and Spoke",
    description:
      "Central focal node surrounded by 4–6 labeled satellite capability or pillar nodes.",
    recommendedTypes: ["content", "section"],
    minElements: 5,
  },
  {
    id: "horizontal_timeline",
    name: "Horizontal Timeline",
    description:
      "Chronological spine with milestone dots, dated headers, and compact descriptions.",
    recommendedTypes: ["content"],
    minElements: 4,
  },
  {
    id: "chart_with_insight_card",
    name: "Chart with Insight Card",
    description:
      "Primary bar, line, or area chart occupying 60% width alongside a structured takeaway card.",
    recommendedTypes: ["data"],
    minElements: 3,
  },
  {
    id: "kpi_donut_showcase",
    name: "KPI Donut Showcase",
    description:
      "Hero doughnut or pie breakdown paired with ranked percentage callouts and headline metric.",
    recommendedTypes: ["data"],
    minElements: 3,
  },
  {
    id: "comparison_table",
    name: "Comparison Table",
    description:
      "Clean native table with styled header row, alternating stripes, and concise summary footnote.",
    recommendedTypes: ["data", "content"],
    minElements: 2,
  },
  {
    id: "numbered_editorial_list",
    name: "Numbered Editorial List",
    description:
      "Large accent numerals stacked vertically beside concise bold titles and one-line explanations.",
    recommendedTypes: ["content"],
    minElements: 4,
  },
  {
    id: "quote_statement",
    name: "Quote Statement",
    description:
      "High-impact statement or pull quote with attribution and minimal geometric anchor.",
    recommendedTypes: ["section", "content"],
    minElements: 2,
  },
  {
    id: "closing_summary",
    name: "Closing Summary",
    description:
      "Memorable closing headline, 3 prioritized next actions or contact info, and visual sign-off.",
    recommendedTypes: ["closing"],
    minElements: 3,
  },
  {
    id: "cover_visual_hero",
    name: "Cover Visual Hero",
    description:
      "Left bold typography balanced with a right bespoke 480x440 inline SVG hero illustration.",
    recommendedTypes: ["cover"],
    minElements: 3,
  },
  {
    id: "split_svg_diagram_right",
    name: "Split SVG Diagram Right",
    description:
      "Left concise borderless thesis with 3 scannable points paired with a right 620x468 bespoke SVG diagram.",
    recommendedTypes: ["content"],
    minElements: 3,
  },
  {
    id: "split_svg_diagram_left",
    name: "Split SVG Diagram Left",
    description:
      "Left 620x468 bespoke SVG terminal, UI mockup, or pipeline diagram paired with right concise highlights.",
    recommendedTypes: ["content"],
    minElements: 3,
  },
  {
    id: "full_canvas_architecture_svg",
    name: "Full Canvas Architecture SVG",
    description:
      "Full-width bespoke SVG layered architecture or hub-and-spoke schematic with minimal outer chrome.",
    recommendedTypes: ["content", "section"],
    minElements: 2,
  },
  {
    id: "visual_before_after",
    name: "Visual Before After",
    description:
      "Two side-by-side bespoke SVG schematics contrasting legacy complexity with the unified target system.",
    recommendedTypes: ["content"],
    minElements: 3,
  },
  {
    id: "native_chart_spotlight",
    name: "Native Chart Spotlight",
    description:
      "Primary native PPTX chart occupying left 60% alongside two oversized callout metrics and synthesis.",
    recommendedTypes: ["data", "content"],
    minElements: 3,
  },
  {
    id: "visual_kpi_hero",
    name: "Visual KPI Hero",
    description:
      "Open editorial KPI columns with prominent 56px tinted icons, oversized figures, and a clean visual bar.",
    recommendedTypes: ["content", "data"],
    minElements: 4,
  },
  {
    id: "visual_timeline_roadmap",
    name: "Visual Timeline Roadmap",
    description:
      "Full-width bespoke SVG curved or stepped roadmap with milestone nodes, version pills, and short labels.",
    recommendedTypes: ["content"],
    minElements: 2,
  },
  {
    id: "executive_matrix_clean",
    name: "Executive Matrix Clean",
    description:
      "Clean native PPTX comparison table (max 5 rows by 4 cols) paired with a compact visual header.",
    recommendedTypes: ["data", "content"],
    minElements: 2,
  },
  {
    id: "closing_visual_cta",
    name: "Closing Visual CTA",
    description:
      "Closing statement paired with a bespoke CLI/brand SVG card and three clean icon-anchored action columns.",
    recommendedTypes: ["closing"],
    minElements: 3,
  },
] as const;

export const LAYOUT_ARCHETYPE_BY_ID: ReadonlyMap<string, LayoutArchetype> =
  new Map(LAYOUT_ARCHETYPES.map((arch) => [arch.id, arch]));

export interface DeckOutlinePage {
  title: string;
  type: DeckPageType;
  layout: string;
  brief: string;
  image_queries: string[];
}

export interface DeckOutline {
  topic: string;
  core_hook: string;
  /** Canvas size in design px (`[widthPx, heightPx]`), defaults to `[1280, 720]`. */
  size?: readonly [number, number];
  pages: DeckOutlinePage[];
}

export interface DeckOutlineIssue {
  severity: "error" | "warning";
  code: string;
  message: string;
  pageIndex?: number;
}

export interface DeckOutlineValidationResult {
  ok: boolean;
  errors: DeckOutlineIssue[];
  warnings: DeckOutlineIssue[];
}

const VALID_PAGE_TYPES = new Set<DeckPageType>([
  "cover",
  "content",
  "data",
  "section",
  "closing",
]);

/** Matches unfilled template tokens or placeholder copy. */
export const PLACEHOLDER_COPY_RE =
  /\b(?:XX%|TBD|TODO|lorem ipsum|insert title|placeholder|\[title\])\b/i;

/** Returns unique placeholder matches found in `text`. */
export function findPlaceholderMatches(text: string): string[] {
  const hits = new Set<string>();
  const globalRe = new RegExp(PLACEHOLDER_COPY_RE.source, "gi");
  let match = globalRe.exec(text);
  while (match !== null) {
    hits.add(match[0]);
    match = globalRe.exec(text);
  }
  return [...hits];
}

/**
 * Validates a `DeckOutline` before locking a deck workflow in `deck_start`.
 * Enforces required metadata, concrete non-placeholder copy, adjacent layout
 * variety, and body layout diversity.
 */
export function validateDeckOutline(
  outline: DeckOutline,
): DeckOutlineValidationResult {
  const errors: DeckOutlineIssue[] = [];
  const warnings: DeckOutlineIssue[] = [];

  if (!outline.topic.trim()) {
    errors.push({
      severity: "error",
      code: "MISSING_TOPIC",
      message: "Outline requires a non-empty topic.",
    });
  } else {
    for (const hit of findPlaceholderMatches(outline.topic)) {
      errors.push({
        severity: "error",
        code: "PLACEHOLDER_COPY",
        message: `Outline topic contains placeholder text "${hit}".`,
      });
    }
  }

  if (!outline.core_hook.trim()) {
    errors.push({
      severity: "error",
      code: "MISSING_CORE_HOOK",
      message: "Outline requires a non-empty core_hook.",
    });
  } else {
    for (const hit of findPlaceholderMatches(outline.core_hook)) {
      errors.push({
        severity: "error",
        code: "PLACEHOLDER_COPY",
        message: `Outline core_hook contains placeholder text "${hit}".`,
      });
    }
  }

  if (outline.size !== undefined) {
    const [w, h] = outline.size;
    if (
      !Number.isFinite(w) ||
      !Number.isFinite(h) ||
      w < 320 ||
      h < 240 ||
      w > 4096 ||
      h > 4096
    ) {
      errors.push({
        severity: "error",
        code: "INVALID_CANVAS_SIZE",
        message: `Invalid outline canvas size [${String(w)}, ${String(h)}]; expected 320..4096 px.`,
      });
    }
  }

  if (!Array.isArray(outline.pages) || outline.pages.length === 0) {
    errors.push({
      severity: "error",
      code: "EMPTY_PAGES",
      message: "Outline must contain at least one page.",
    });
    return { ok: false, errors, warnings };
  }

  const bodyLayouts = new Set<string>();
  let bodyCount = 0;
  let prevBodyLayout: string | undefined;

  for (let i = 0; i < outline.pages.length; i += 1) {
    const page = outline.pages[i];
    if (!page) continue;

    if (!page.title.trim()) {
      errors.push({
        severity: "error",
        code: "MISSING_PAGE_TITLE",
        message: `Page ${i} is missing a title.`,
        pageIndex: i,
      });
    }
    if (!VALID_PAGE_TYPES.has(page.type)) {
      errors.push({
        severity: "error",
        code: "INVALID_PAGE_TYPE",
        message: `Page ${i} has invalid type "${String(page.type)}".`,
        pageIndex: i,
      });
    }
    if (!page.layout.trim()) {
      errors.push({
        severity: "error",
        code: "MISSING_PAGE_LAYOUT",
        message: `Page ${i} is missing a layout archetype.`,
        pageIndex: i,
      });
    } else if (!LAYOUT_ARCHETYPE_BY_ID.has(page.layout.trim())) {
      warnings.push({
        severity: "warning",
        code: "UNKNOWN_LAYOUT_ARCHETYPE",
        message: `Page ${i} uses custom layout "${page.layout}" outside the 12 built-in archetypes.`,
        pageIndex: i,
      });
    }
    if (!page.brief.trim()) {
      errors.push({
        severity: "error",
        code: "MISSING_PAGE_BRIEF",
        message: `Page ${i} is missing a brief.`,
        pageIndex: i,
      });
    }

    for (const [field, value] of [
      ["title", page.title],
      ["brief", page.brief],
    ] as const) {
      for (const hit of findPlaceholderMatches(value)) {
        errors.push({
          severity: "error",
          code: "PLACEHOLDER_COPY",
          message: `Page ${i} ${field} contains placeholder text "${hit}".`,
          pageIndex: i,
        });
      }
    }

    const isBody = page.type === "content" || page.type === "data";
    const normalizedLayout = page.layout.trim();
    if (isBody) {
      bodyCount += 1;
      if (normalizedLayout) bodyLayouts.add(normalizedLayout);
      if (prevBodyLayout !== undefined && prevBodyLayout === normalizedLayout) {
        errors.push({
          severity: "error",
          code: "REPEATED_ADJACENT_LAYOUT",
          message: `Page ${i} repeats the adjacent body layout "${normalizedLayout}" from page ${i - 1}.`,
          pageIndex: i,
        });
      }
      prevBodyLayout = normalizedLayout;
    } else {
      prevBodyLayout = undefined;
    }
  }

  if (bodyCount >= 4 && bodyLayouts.size < 3) {
    warnings.push({
      severity: "warning",
      code: "LOW_LAYOUT_DIVERSITY",
      message: `Outline has ${bodyCount} content/data slides but only ${bodyLayouts.size} distinct layout(s); aim for at least 3.`,
    });
  }

  return { ok: errors.length === 0, errors, warnings };
}
