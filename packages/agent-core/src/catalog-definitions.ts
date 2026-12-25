import { protocolSummary } from "@wasmoffice/wasm/protocol-manifest";
import type {
  ToolDefinition,
  ToolFormat,
  ToolStringSchema,
} from "./catalog.js";

const allFormats: readonly ToolFormat[] = ["docx", "xlsx", "pptx", "pdf"];

export function getProtocolProjectionSummary(): {
  readonly totalPublicOperations: number;
  readonly totalBatchableOperations: number;
  readonly byFormat: typeof protocolSummary;
} {
  return {
    totalPublicOperations:
      protocolSummary.docx.publicCount +
      protocolSummary.xlsx.publicCount +
      protocolSummary.pptx.publicCount +
      protocolSummary.pdf.publicCount,
    totalBatchableOperations:
      protocolSummary.docx.batchableCount +
      protocolSummary.xlsx.batchableCount +
      protocolSummary.pptx.batchableCount +
      protocolSummary.pdf.batchableCount,
    byFormat: protocolSummary,
  };
}

const formatSchema: ToolStringSchema = {
  type: "string",
  enum: allFormats,
  description: "Target Office document format.",
};

const documentIdSchema: ToolStringSchema = {
  type: "string",
  minLength: 1,
  maxLength: 256,
  description: "Authorized document identifier.",
};

const aggregateProtocol = getProtocolProjectionSummary();

/** Standard core tool descriptors shared across CLI, MCP, and Web adapters. */
export const CORE_TOOL_DEFINITIONS: readonly ToolDefinition[] = [
  {
    name: "list_documents",
    summary: "List authorized workspace documents.",
    description:
      "List documents explicitly authorized in the current host policy and workspace scope.",
    access: "read",
    capabilities: allFormats,
    formats: allFormats,
    parameters: {
      type: "object",
      properties: {
        format: formatSchema,
      },
      additionalProperties: false,
    },
  },
  {
    name: "inspect_document",
    summary: "Inspect document metadata, status, and capabilities.",
    description:
      "Probe format, metadata, encryption/protection status, risks, and capabilities for an authorized document.",
    access: "read",
    capabilities: allFormats,
    formats: allFormats,
    parameters: {
      type: "object",
      properties: {
        documentId: documentIdSchema,
        mode: { type: "string", enum: ["quick", "full"], default: "quick" },
      },
      required: ["documentId"],
      additionalProperties: false,
    },
    protocol: {
      publicCount: aggregateProtocol.totalPublicOperations,
      access: "ReadOnly",
    },
  },
  {
    name: "get_outline",
    summary: "Read document outline and structural headings.",
    description:
      "Return structural outline (headings, sheets, slides, or pages) for chunked navigation.",
    access: "read",
    capabilities: allFormats,
    formats: allFormats,
    parameters: {
      type: "object",
      properties: {
        documentId: documentIdSchema,
        maxItems: { type: "integer", min: 1, max: 500 },
      },
      required: ["documentId"],
      additionalProperties: false,
    },
    protocol: { access: "ReadOnly" },
  },
  {
    name: "read_blocks",
    summary: "Read a bounded slice of structured content blocks.",
    description:
      "Read structured blocks with P28 anchors using cursor/offset pagination within byte limits.",
    access: "read",
    capabilities: allFormats,
    formats: allFormats,
    parameters: {
      type: "object",
      properties: {
        documentId: documentIdSchema,
        offset: { type: "integer", min: 0 },
        limit: { type: "integer", min: 1, max: 200 },
        sheet: { type: "string", minLength: 1, maxLength: 256 },
        page: { type: "integer", min: 0 },
      },
      required: ["documentId"],
      additionalProperties: false,
    },
    protocol: { access: "ReadOnly" },
  },
  {
    name: "search_text",
    summary: "Search authorized document text with anchored hits.",
    description:
      "Search text across an authorized document and return bounded P28-anchored matches.",
    access: "read",
    capabilities: allFormats,
    formats: allFormats,
    parameters: {
      type: "object",
      properties: {
        documentId: documentIdSchema,
        query: { type: "string", minLength: 1, maxLength: 512 },
        matchCase: { type: "boolean" },
        maxHits: { type: "integer", min: 1, max: 200 },
      },
      required: ["documentId", "query"],
      additionalProperties: false,
    },
    protocol: { access: "ReadOnly" },
  },
  {
    name: "get_location_preview",
    summary: "Preview excerpt and context for a versioned citation.",
    description:
      "Resolve a versioned P28 DocumentLocation anchor and return its bounded preview excerpt.",
    access: "preview",
    capabilities: allFormats,
    formats: allFormats,
    parameters: {
      type: "object",
      properties: {
        documentId: documentIdSchema,
        revision: { type: "integer", min: 0 },
        contentVersion: { type: "string", minLength: 1, maxLength: 256 },
        part: { type: "string", maxLength: 512 },
        sheet: { type: "string", minLength: 1, maxLength: 256 },
        sheetId: { type: "string", minLength: 1, maxLength: 256 },
        sheetName: { type: "string", minLength: 1, maxLength: 256 },
        row: { type: "integer", min: 1 },
        col: { type: "integer", min: 1 },
        a1: { type: "string", minLength: 1, maxLength: 32 },
        matchField: { type: "string", minLength: 1, maxLength: 64 },
        objectId: { type: "string", minLength: 1, maxLength: 256 },
        slideIndex: { type: "integer", min: 0 },
        path: {
          type: "array",
          items: { type: "integer", min: 0 },
          maxItems: 32,
        },
        page: { type: "integer", min: 0 },
        startUtf16: { type: "integer", min: 0 },
        endUtf16: { type: "integer", min: 0 },
      },
      required: ["documentId", "revision"],
      additionalProperties: false,
    },
    protocol: { access: "ReadOnly" },
  },
  {
    name: "audit_document",
    summary: "Audit document for risks, redaction, or layout issues.",
    description:
      "Run local deterministic audit checks (privacy, hidden content, formulas, overflow, accessibility).",
    access: "read",
    capabilities: ["audit"],
    formats: allFormats,
    parameters: {
      type: "object",
      properties: {
        documentId: documentIdSchema,
        categories: {
          type: "array",
          items: { type: "string", minLength: 1, maxLength: 64 },
          maxItems: 16,
        },
      },
      required: ["documentId"],
      additionalProperties: false,
    },
    protocol: { access: "ReadOnly" },
  },
  {
    name: "replace_text",
    summary: "Preview or apply literal text replacement.",
    description:
      "Replace matching text inside an authorized document at an explicit revision, returning a receipt when committed.",
    access: "write",
    capabilities: ["docx", "pptx"],
    formats: ["docx", "pptx"],
    requiresWrite: true,
    parameters: {
      type: "object",
      properties: {
        documentId: documentIdSchema,
        revision: { type: "integer", min: 0 },
        search: { type: "string", minLength: 1, maxLength: 2048 },
        replacement: { type: "string", maxLength: 8192 },
        matchCase: { type: "boolean" },
        wholeWord: { type: "boolean" },
        dryRun: { type: "boolean" },
      },
      required: ["documentId", "revision", "search", "replacement"],
      additionalProperties: false,
    },
    protocol: {
      operation: "replaceAll",
      access: "Mutating",
      batchableCount:
        protocolSummary.docx.batchableCount +
        protocolSummary.pptx.batchableCount,
    },
  },
  {
    name: "apply_batch",
    summary: "Preview or commit an atomic command batch.",
    description:
      "Execute an atomic P34 batch of approved document operations at an explicit revision with receipt verification.",
    access: "write",
    capabilities: allFormats,
    formats: allFormats,
    requiresWrite: true,
    parameters: {
      type: "object",
      properties: {
        documentId: documentIdSchema,
        revision: { type: "integer", min: 0 },
        label: { type: "string", minLength: 1, maxLength: 128 },
        commands: {
          type: "array",
          items: { type: "object", properties: {}, additionalProperties: true },
          minItems: 1,
          maxItems: 128,
        },
        dryRun: { type: "boolean" },
        candidateId: { type: "string", minLength: 1, maxLength: 128 },
      },
      required: ["documentId", "revision", "label", "commands"],
      additionalProperties: false,
    },
    protocol: {
      operation: "executeBatch",
      access: "Mutating",
      batchableCount: aggregateProtocol.totalBatchableOperations,
    },
  },
  {
    name: "render_slide",
    summary: "Render a slide/page thumbnail or cropped region.",
    description:
      "Render a bounded PNG preview of a slide/page or element region. Blocked when redaction cannot guarantee safety.",
    access: "render",
    capabilities: ["render"],
    formats: allFormats,
    requiresScreenshot: true,
    parameters: {
      type: "object",
      properties: {
        documentId: documentIdSchema,
        page: { type: "integer", min: 0 },
        maxWidth: { type: "integer", min: 16, max: 2048 },
        maxHeight: { type: "integer", min: 16, max: 2048 },
      },
      required: ["documentId", "page"],
      additionalProperties: false,
    },
    protocol: { access: "ReadOnly" },
  },
  {
    name: "get_skill",
    summary: "Load an approved SKILL.md guide on demand.",
    description: "Fetch the body of a host-approved skill guide by id or name.",
    access: "skill",
    capabilities: ["skill"],
    parameters: {
      type: "object",
      properties: {
        skill: { type: "string", minLength: 1, maxLength: 128 },
      },
      required: ["skill"],
      additionalProperties: false,
    },
  },
  {
    name: "deck_start",
    summary: "Initialize a deck plan with theme and outline.",
    description:
      "Start a multi-slide deck generation session locking theme, slide count, and page outlines.",
    access: "write",
    capabilities: ["deck", "pptx"],
    formats: ["pptx"],
    requiresWrite: true,
    parameters: {
      type: "object",
      properties: {
        title: { type: "string", minLength: 1, maxLength: 256 },
        theme: { type: "string", minLength: 1, maxLength: 64 },
        outline: {
          type: "array",
          items: { type: "string", minLength: 1, maxLength: 256 },
          minItems: 1,
          maxItems: 50,
        },
      },
      required: ["title", "outline"],
      additionalProperties: false,
    },
  },
  {
    name: "deck_page",
    summary: "Submit or validate a single deck slide payload.",
    description:
      "Validate and store structured elements and text measurements for one planned deck slide.",
    access: "write",
    capabilities: ["deck", "pptx"],
    formats: ["pptx"],
    requiresWrite: true,
    parameters: {
      type: "object",
      properties: {
        deckId: { type: "string", minLength: 1, maxLength: 128 },
        pageIndex: { type: "integer", min: 0 },
        title: { type: "string", maxLength: 256 },
        elements: {
          type: "array",
          items: { type: "object", properties: {}, additionalProperties: true },
          maxItems: 128,
        },
      },
      required: ["deckId", "pageIndex", "elements"],
      additionalProperties: false,
    },
  },
  {
    name: "deck_build",
    summary: "Build final deck candidate rejecting missing pages.",
    description:
      "Assemble all planned slides into a PPTX candidate. Fails with MISSING_PAGE if any planned page is absent.",
    access: "write",
    capabilities: ["deck", "pptx"],
    formats: ["pptx"],
    requiresWrite: true,
    parameters: {
      type: "object",
      properties: {
        deckId: { type: "string", minLength: 1, maxLength: 128 },
      },
      required: ["deckId"],
      additionalProperties: false,
    },
  },
  {
    name: "deck_replace",
    summary: "Regenerate a single slide leaving other slides unchanged.",
    description:
      "Replace one slide inside an existing deck plan without modifying sibling slides.",
    access: "write",
    capabilities: ["deck", "pptx"],
    formats: ["pptx"],
    requiresWrite: true,
    parameters: {
      type: "object",
      properties: {
        deckId: { type: "string", minLength: 1, maxLength: 128 },
        pageIndex: { type: "integer", min: 0 },
        title: { type: "string", maxLength: 256 },
        elements: {
          type: "array",
          items: { type: "object", properties: {}, additionalProperties: true },
          maxItems: 128,
        },
      },
      required: ["deckId", "pageIndex", "elements"],
      additionalProperties: false,
    },
  },
  {
    name: "deck_audit",
    summary: "Audit deck slides for layout, overflow, and policy issues.",
    description:
      "Inspect planned or built deck slides for missing pages, text overflow, and hidden/sensitive markers.",
    access: "read",
    capabilities: ["deck", "audit"],
    formats: ["pptx"],
    parameters: {
      type: "object",
      properties: {
        deckId: { type: "string", minLength: 1, maxLength: 128 },
        pageIndex: { type: "integer", min: 0 },
      },
      required: ["deckId"],
      additionalProperties: false,
    },
  },
  {
    name: "deck_render",
    summary: "Render numbered deck slide thumbnail or element crop.",
    description:
      "Render numbered slide thumbnails or element crops for visual review under screenshot privacy policy.",
    access: "render",
    capabilities: ["deck", "render"],
    formats: ["pptx"],
    requiresScreenshot: true,
    parameters: {
      type: "object",
      properties: {
        deckId: { type: "string", minLength: 1, maxLength: 128 },
        pageIndex: { type: "integer", min: 0 },
        elementId: { type: "string", minLength: 1, maxLength: 128 },
        maxWidth: { type: "integer", min: 16, max: 2048 },
        maxHeight: { type: "integer", min: 16, max: 2048 },
      },
      required: ["deckId"],
      additionalProperties: false,
    },
  },
];
