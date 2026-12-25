/**
 * Default per-session isolated `ToolCatalog` and `ToolPolicy` factory for
 * `createMcpHttpHandler`. Exposes deck workflow tools (`deck_start`, `deck_page`,
 * `deck_replace`, `deck_build`, `deck_audit`) and `get_skill`.
 */

import {
  ToolCatalog,
  type ToolObjectSchema,
  type ToolPolicy,
} from "./catalog.js";
import type {
  DeckOutline,
  DeckPageInput,
  DeckSessionManager,
  DeckStyle,
} from "./deck/index.js";
import { AgentError } from "./errors.js";
import { isPlainObject } from "./mcp-http-protocol.js";
import type { SkillRegistry } from "./skills.js";

export function buildDefaultPolicy(
  authenticated: boolean,
  maxOutputBytes: number,
): ToolPolicy {
  return {
    allowedCapabilities: ["deck", "pptx", "skill", "audit"],
    allowedFormats: ["docx", "xlsx", "pptx", "pdf"],
    allowedDocumentIds: [],
    allowWrites: authenticated,
    allowNetwork: false,
    allowScreenshots: false,
    maxOutputBytes,
    maxToolTimeoutMs: 30_000,
  };
}

export function buildDefaultSessionCatalog(
  deck: DeckSessionManager,
  skills: SkillRegistry,
): ToolCatalog {
  const catalog = new ToolCatalog();

  const pageInputParams: ToolObjectSchema = {
    type: "object",
    properties: {
      pageIndex: {
        type: "integer",
        min: 0,
        description: "0-based slide index.",
      },
      page: {
        type: "object",
        properties: {},
        additionalProperties: true,
        description:
          "Declarative DeckPageSpec or { svg, title?, type?, layout?, notes? } payload.",
      },
    },
    required: ["pageIndex", "page"],
    additionalProperties: false,
  };

  catalog.register(
    {
      name: "deck_start",
      summary: "Initialize a deck plan with style preset and outline.",
      description:
        "Lock a theme style (preset name or DeckStyle object) and slide outline for this isolated MCP session.",
      access: "write",
      capabilities: ["deck", "pptx"],
      formats: ["pptx"],
      requiresWrite: true,
      parameters: {
        type: "object",
        properties: {
          style: {
            type: "string",
            minLength: 1,
            maxLength: 64,
            description: "Built-in style preset name.",
          },
          styleOverrides: {
            type: "object",
            properties: {},
            additionalProperties: true,
            description:
              "Optional partial DeckStyle object overriding the preset.",
          },
          outline: {
            type: "object",
            properties: {},
            additionalProperties: true,
            description: "DeckOutline object containing core_hook and pages[].",
          },
        },
        required: ["outline"],
        additionalProperties: false,
      },
    },
    (args) => {
      const styleArg = isPlainObject(args.styleOverrides)
        ? (args.styleOverrides as Partial<DeckStyle>)
        : typeof args.style === "string"
          ? args.style
          : undefined;
      const outlineArg = args.outline as DeckOutline;
      const result = deck.start({
        ...(styleArg !== undefined ? { style: styleArg } : {}),
        outline: outlineArg,
      });
      if (!result.ok) {
        throw new AgentError("INVALID_INPUT", result.message, {
          details: {
            code: result.code,
            errors: result.errors,
            warnings: result.warnings,
          },
          retryable: false,
        });
      }
      return { data: result };
    },
  );

  catalog.register(
    {
      name: "deck_page",
      summary: "Validate and store one deck slide.",
      description:
        "Validate, resolve, audit, and store a single slide at pageIndex inside this session's deck.",
      access: "write",
      capabilities: ["deck", "pptx"],
      formats: ["pptx"],
      requiresWrite: true,
      parameters: pageInputParams,
    },
    (args) => {
      const result = deck.putPage(
        args.pageIndex as number,
        args.page as DeckPageInput,
      );
      if (!result.ok) {
        throw new AgentError("INVALID_INPUT", result.message, {
          details: { code: result.code },
          retryable: false,
        });
      }
      return { data: result };
    },
  );

  catalog.register(
    {
      name: "deck_replace",
      summary: "Replace one slide leaving sibling slides untouched.",
      description:
        "Re-resolve and re-audit only pageIndex inside this session's deck.",
      access: "write",
      capabilities: ["deck", "pptx"],
      formats: ["pptx"],
      requiresWrite: true,
      parameters: pageInputParams,
    },
    (args) => {
      const result = deck.replacePage(
        args.pageIndex as number,
        args.page as DeckPageInput,
      );
      if (!result.ok) {
        throw new AgentError("INVALID_INPUT", result.message, {
          details: { code: result.code },
          retryable: false,
        });
      }
      return { data: result };
    },
  );

  catalog.register(
    {
      name: "deck_build",
      summary: "Assemble deck rejecting missing pages.",
      description:
        "Build all planned slides in order. Rejects with MISSING_PAGE if any outline page is absent.",
      access: "write",
      capabilities: ["deck", "pptx"],
      formats: ["pptx"],
      requiresWrite: true,
      parameters: {
        type: "object",
        properties: {},
        additionalProperties: false,
      },
    },
    () => {
      const result = deck.build();
      if (!result.ok) {
        throw new AgentError(
          result.code === "MISSING_PAGE" ? "MISSING_PAGE" : "INVALID_INPUT",
          result.message,
          { details: { missingPages: result.missingPages }, retryable: false },
        );
      }
      return { data: result };
    },
  );

  catalog.register(
    {
      name: "deck_audit",
      summary: "Inspect current session deck status and audit summary.",
      description:
        "Return completion status, missing pages, audit status, and blocked screenshots for this session.",
      access: "read",
      capabilities: ["deck", "audit"],
      formats: ["pptx"],
      parameters: {
        type: "object",
        properties: {
          pageIndex: {
            type: "integer",
            min: 0,
            description: "Optional 0-based page index.",
          },
        },
        additionalProperties: false,
      },
    },
    (args) => {
      const status = deck.status();
      if (typeof args.pageIndex === "number") {
        const snap = deck.snapshot();
        const found = snap.pages.find((p) => p.pageIndex === args.pageIndex);
        if (!found) {
          throw new AgentError(
            "MISSING_PAGE",
            `Page index ${args.pageIndex} has not been authored`,
            { details: { pageIndex: args.pageIndex }, retryable: false },
          );
        }
        return {
          data: {
            pageIndex: found.pageIndex,
            audit: found.audit,
            redaction: found.redaction,
            warnings: found.warnings,
          },
        };
      }
      return { data: status };
    },
  );

  catalog.register(
    {
      name: "get_skill",
      summary: "Load an approved SKILL.md guide on demand.",
      description:
        "Fetch the body and metadata of an approved host skill guide by id or name.",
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
    (args) => {
      const skill = skills.load(args.skill as string);
      return {
        data: {
          id: skill.id,
          name: skill.name,
          description: skill.description,
          source: skill.source,
          body: skill.body,
          ...(skill.references !== undefined
            ? { references: skill.references }
            : {}),
        },
      };
    },
  );

  return catalog;
}
