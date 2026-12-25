import type {
  DeckSessionManager,
  DeckOutline,
  DeckPageSpec,
} from "@wasmoffice/agent-core/deck";
import type {
  CopilotDeckProgress,
  CopilotDeckStageId,
  CopilotDeckStageStatus,
  CopilotDeckStep,
  CopilotDeckThumbnail,
} from "./controller-types.js";

const BASE_DECK_STEPS: readonly CopilotDeckStep[] = Object.freeze([
  Object.freeze({ id: "style", label: "Style", status: "pending" }),
  Object.freeze({ id: "outline", label: "Outline", status: "pending" }),
  Object.freeze({ id: "pages", label: "Pages", status: "pending" }),
  Object.freeze({ id: "audit", label: "Audit", status: "pending" }),
  Object.freeze({ id: "build", label: "Build", status: "pending" }),
]);

function withStepStatus(
  steps: readonly CopilotDeckStep[],
  id: CopilotDeckStageId,
  status: CopilotDeckStageStatus,
  detail?: string,
): readonly CopilotDeckStep[] {
  return steps.map((step) =>
    step.id === id
      ? {
          id: step.id,
          label: step.label,
          status,
          ...(detail !== undefined ? { detail } : {}),
        }
      : step,
  );
}

function sanitizeTopic(rawTopic: string): string {
  const cleaned = rawTopic.trim();
  return cleaned.length > 0 ? cleaned : "Product Strategy Overview";
}

function buildDefaultOutline(topic: string): DeckOutline {
  return {
    topic,
    core_hook: `Actionable roadmap and measurable outcomes for ${topic}.`,
    size: [1280, 720],
    pages: [
      {
        title: topic,
        type: "cover",
        layout: "cover_typography_hero",
        brief: `Executive framing and strategic thesis for ${topic}.`,
        image_queries: [],
      },
      {
        title: "Key Metrics and Momentum",
        type: "content",
        layout: "executive_kpi_cards",
        brief: `Primary milestones, operational benchmarks, and delivery targets for ${topic}.`,
        image_queries: [],
      },
      {
        title: "Next Steps and Ownership",
        type: "closing",
        layout: "closing_summary",
        brief: `Prioritized actions, owners, and immediate review dates for ${topic}.`,
        image_queries: [],
      },
    ],
  };
}

function buildPageSpec(outline: DeckOutline, pageIndex: number): DeckPageSpec {
  const entry = outline.pages[pageIndex]!;
  if (entry.type === "cover") {
    return {
      title: entry.title,
      type: "cover",
      layout: entry.layout,
      background: "#0A0A0A",
      elements: [
        {
          type: "shape",
          shape: "rect",
          x: 72,
          y: 120,
          w: 96,
          h: 8,
          fill: "#B6F028",
          role: "decor",
        },
        {
          type: "text",
          x: 72,
          y: 168,
          w: 1080,
          h: 180,
          text: entry.title,
          sizePt: 44,
          bold: true,
          color: "#FFFFFF",
        },
        {
          type: "text",
          x: 72,
          y: 368,
          w: 900,
          h: 96,
          text: outline.core_hook,
          sizePt: 20,
          color: "#E4E4E7",
        },
      ],
    };
  }
  if (entry.type === "closing") {
    return {
      title: entry.title,
      type: "closing",
      layout: entry.layout,
      background: "#0A0A0A",
      elements: [
        {
          type: "text",
          x: 72,
          y: 120,
          w: 1080,
          h: 90,
          text: entry.title,
          sizePt: 36,
          bold: true,
          color: "#FFFFFF",
        },
        {
          type: "shape",
          shape: "rect",
          x: 72,
          y: 230,
          w: 1136,
          h: 3,
          fill: "#B6F028",
          role: "decor",
        },
        {
          type: "text",
          x: 72,
          y: 276,
          w: 1000,
          h: 220,
          text: "1. Confirm scope and owners\n2. Review draft slides with stakeholders\n3. Approve final candidate for export",
          sizePt: 20,
          color: "#E4E4E7",
        },
      ],
    };
  }
  return {
    title: entry.title,
    type: "content",
    layout: entry.layout,
    background: "#FFFFFF",
    elements: [
      {
        type: "text",
        x: 72,
        y: 64,
        w: 1136,
        h: 72,
        text: entry.title,
        sizePt: 30,
        bold: true,
        color: "#0A0A0A",
      },
      {
        type: "shape",
        shape: "rect",
        x: 72,
        y: 196,
        w: 356,
        h: 260,
        fill: "#F4F4F5",
        role: "card",
      },
      {
        type: "text",
        x: 96,
        y: 228,
        w: 308,
        h: 180,
        text: "Focus\nClear milestones anchored to measurable goals.",
        sizePt: 18,
        color: "#0A0A0A",
      },
      {
        type: "shape",
        shape: "rect",
        x: 462,
        y: 196,
        w: 356,
        h: 260,
        fill: "#F4F4F5",
        role: "card",
      },
      {
        type: "text",
        x: 486,
        y: 228,
        w: 308,
        h: 180,
        text: "Quality\nAutomated layout audit checks readability and bounds.",
        sizePt: 18,
        color: "#0A0A0A",
      },
      {
        type: "shape",
        shape: "rect",
        x: 852,
        y: 196,
        w: 356,
        h: 260,
        fill: "#F4F4F5",
        role: "card",
      },
      {
        type: "text",
        x: 876,
        y: 228,
        w: 308,
        h: 180,
        text: "Control\nEvery change stays in candidate review until approved.",
        sizePt: 18,
        color: "#0A0A0A",
      },
    ],
  };
}

export interface DeckFlowResult {
  readonly progress: CopilotDeckProgress;
  readonly summary: string;
  readonly ok: boolean;
}

/**
 * Drives `DeckSessionManager` through style, outline, page authoring, audit,
 * and build verification, emitting UI progress snapshots at each stage.
 */
export function runLocalDeckPlan(
  rawTopic: string,
  session: DeckSessionManager,
  onProgress: (progress: CopilotDeckProgress) => void,
  signal?: AbortSignal,
): DeckFlowResult {
  const topic = sanitizeTopic(rawTopic);
  let steps = BASE_DECK_STEPS;
  let thumbnails: CopilotDeckThumbnail[] = [];

  const emit = () => {
    onProgress({
      topic,
      steps,
      thumbnails,
    });
  };

  const checkAbort = () => {
    if (signal?.aborted) {
      throw new DOMException("Deck planning cancelled", "AbortError");
    }
  };

  checkAbort();
  steps = withStepStatus(steps, "style", "running", "Locking style preset");
  emit();

  const outline = buildDefaultOutline(topic);
  steps = withStepStatus(steps, "style", "done", "editorial-lime");
  steps = withStepStatus(steps, "outline", "running", "Validating outline");
  emit();

  checkAbort();
  const started = session.start({ style: "editorial-lime", outline });
  if (!started.ok) {
    steps = withStepStatus(steps, "outline", "failed", started.message);
    emit();
    return {
      ok: false,
      progress: { topic, steps, thumbnails },
      summary: `Deck outline rejected: ${started.message}`,
    };
  }

  thumbnails = outline.pages.map((page, index) => ({
    pageNumber: index + 1,
    title: page.title,
    archetype: page.layout,
    status: "pending",
  }));
  steps = withStepStatus(
    steps,
    "outline",
    "done",
    `${outline.pages.length} slides`,
  );
  steps = withStepStatus(steps, "pages", "running", "Authoring slides");
  emit();

  const updatedThumbs: CopilotDeckThumbnail[] = [...thumbnails];
  for (let i = 0; i < outline.pages.length; i += 1) {
    checkAbort();
    const spec = buildPageSpec(outline, i);
    const put = session.putPage(i, spec);
    if (!put.ok) {
      updatedThumbs[i] = {
        pageNumber: i + 1,
        title: spec.title,
        archetype: spec.layout,
        status: "failed",
      };
      thumbnails = [...updatedThumbs];
      steps = withStepStatus(steps, "pages", "failed", put.message);
      emit();
      return {
        ok: false,
        progress: { topic, steps, thumbnails },
        summary: `Slide #${i + 1} failed validation: ${put.message}`,
      };
    }
    updatedThumbs[i] = {
      pageNumber: i + 1,
      title: put.page.title,
      archetype: put.page.layout,
      status: put.audit.ok ? "ready" : "warning",
    };
    thumbnails = [...updatedThumbs];
    emit();
  }

  steps = withStepStatus(
    steps,
    "pages",
    "done",
    `${outline.pages.length}/${outline.pages.length} authored`,
  );
  steps = withStepStatus(steps, "audit", "running", "Auditing slide layouts");
  emit();

  checkAbort();
  const status = session.status();
  steps = withStepStatus(
    steps,
    "audit",
    "done",
    status.auditOk ? "Layout audit passed" : "Warnings present",
  );
  steps = withStepStatus(steps, "build", "running", "Verifying completeness");
  emit();

  const built = session.build();
  if (!built.ok) {
    steps = withStepStatus(steps, "build", "failed", built.message);
    emit();
    return {
      ok: false,
      progress: { topic, steps, thumbnails },
      summary: `Deck build blocked: ${built.message}`,
    };
  }

  steps = withStepStatus(
    steps,
    "build",
    "done",
    `${built.pages.length} slides verified`,
  );
  emit();

  return {
    ok: true,
    progress: { topic, steps, thumbnails },
    summary: `Prepared a ${built.pages.length}-slide draft plan for "${topic}" (style: ${built.style.name}, audit: ${built.auditOk ? "pass" : "warnings"}). No document edits have been applied.`,
  };
}
