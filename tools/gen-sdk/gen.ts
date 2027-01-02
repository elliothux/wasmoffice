import fs from "node:fs";
import path from "node:path";

interface ArtifactDef {
  id: string;
  moonPackage: string;
  wasmFile: string;
  kind: "headless" | "view" | "embedded" | "output";
  format: "docx" | "xlsx" | "pptx" | "pdf";
  exportPrefix: string;
}

interface CommandDef {
  name: string;
  mutates: boolean;
  summary: string;
}

interface SdkSchema {
  abiVersion: number;
  stagingBytes: number;
  errorCodes: string[];
  permissions: string[];
  artifacts: ArtifactDef[];
  commands: Record<string, CommandDef[]>;
}

const SCRIPT_DIR = path.dirname(new URL(import.meta.url).pathname);
const REPO_ROOT = path.resolve(SCRIPT_DIR, "../..");
const SCHEMA_PATH = path.join(SCRIPT_DIR, "schema.json");
const MOON_OUT_PATH = path.join(
  REPO_ROOT,
  "modules/sdk/src/wire/common/protocol.generated.mbt",
);
const TS_OUT_PATH = path.join(
  REPO_ROOT,
  "packages/wasm/src/protocol.generated.ts",
);

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function assertString(value: unknown, label: string): string {
  if (typeof value !== "string" || value.length === 0) {
    throw new Error(`Expected non-empty string for ${label}`);
  }
  return value;
}

function assertNumber(value: unknown, label: string): number {
  if (typeof value !== "number" || !Number.isInteger(value) || value <= 0) {
    throw new Error(`Expected positive integer for ${label}`);
  }
  return value;
}

function assertStringArray(value: unknown, label: string): string[] {
  if (!Array.isArray(value) || value.length === 0) {
    throw new Error(`Expected non-empty array for ${label}`);
  }
  return value.map((item, i) => assertString(item, `${label}[${i}]`));
}

function loadSchema(): SdkSchema {
  const raw: unknown = JSON.parse(fs.readFileSync(SCHEMA_PATH, "utf-8"));
  if (!isRecord(raw)) {
    throw new Error("schema.json root must be an object");
  }
  const abiVersion = assertNumber(raw["abiVersion"], "abiVersion");
  const stagingBytes = assertNumber(raw["stagingBytes"], "stagingBytes");
  const errorCodes = assertStringArray(raw["errorCodes"], "errorCodes");
  const permissions = assertStringArray(raw["permissions"], "permissions");

  const rawArtifacts = raw["artifacts"];
  if (!Array.isArray(rawArtifacts) || rawArtifacts.length === 0) {
    throw new Error("Expected non-empty artifacts array");
  }
  const artifacts: ArtifactDef[] = rawArtifacts.map((item, i) => {
    if (!isRecord(item)) {
      throw new Error(`artifacts[${i}] must be an object`);
    }
    const kind = assertString(item["kind"], `artifacts[${i}].kind`);
    if (
      kind !== "headless" &&
      kind !== "view" &&
      kind !== "embedded" &&
      kind !== "output"
    ) {
      throw new Error(`Invalid artifact kind: ${kind}`);
    }
    const format = assertString(item["format"], `artifacts[${i}].format`);
    if (
      format !== "docx" &&
      format !== "xlsx" &&
      format !== "pptx" &&
      format !== "pdf"
    ) {
      throw new Error(`Invalid artifact format: ${format}`);
    }
    return {
      id: assertString(item["id"], `artifacts[${i}].id`),
      moonPackage: assertString(
        item["moonPackage"],
        `artifacts[${i}].moonPackage`,
      ),
      wasmFile: assertString(item["wasmFile"], `artifacts[${i}].wasmFile`),
      kind,
      format,
      exportPrefix: assertString(
        item["exportPrefix"],
        `artifacts[${i}].exportPrefix`,
      ),
    };
  });

  const rawCommands = raw["commands"];
  if (!isRecord(rawCommands)) {
    throw new Error("commands must be an object");
  }
  const commands: Record<string, CommandDef[]> = {};
  for (const artifact of artifacts) {
    const list = rawCommands[artifact.id];
    if (!Array.isArray(list) || list.length === 0) {
      throw new Error(`Missing commands for artifact ${artifact.id}`);
    }
    commands[artifact.id] = list.map((item, i) => {
      if (!isRecord(item)) {
        throw new Error(`commands.${artifact.id}[${i}] must be an object`);
      }
      if (typeof item["mutates"] !== "boolean") {
        throw new Error(
          `Expected boolean for commands.${artifact.id}[${i}].mutates`,
        );
      }
      return {
        name: assertString(item["name"], `commands.${artifact.id}[${i}].name`),
        mutates: item["mutates"],
        summary: assertString(
          item["summary"],
          `commands.${artifact.id}[${i}].summary`,
        ),
      };
    });
  }
  return {
    abiVersion,
    stagingBytes,
    errorCodes,
    permissions,
    artifacts,
    commands,
  };
}

function toUpperSnake(value: string): string {
  return value
    .replaceAll(/([a-z0-9])([A-Z])/g, "$1_$2")
    .replaceAll(/[^a-zA-Z0-9]+/g, "_")
    .toUpperCase();
}

function toPascal(value: string): string {
  return value
    .split(/[^a-zA-Z0-9]+/)
    .filter((part) => part.length > 0)
    .map((part) => `${part[0]?.toUpperCase() ?? ""}${part.slice(1)}`)
    .join("");
}

function renderMoonBit(schema: SdkSchema): string {
  const lines: string[] = [
    "// Generated by tools/gen-sdk/gen.ts from schema.json. DO NOT EDIT.",
    "",
    "///|",
    `pub const ABI_VERSION : Int32 = ${schema.abiVersion}`,
    "",
    "///|",
    `pub const STAGING_BYTES : Int32 = ${schema.stagingBytes}`,
    "",
    "///|",
    "#derive(Debug, Eq, Hash)",
    "pub(all) enum ErrorCode {",
    ...schema.errorCodes.map((code) => `  ${code}`),
    "}",
    "",
    "///|",
    "pub fn ErrorCode::wire_name(self : ErrorCode) -> String {",
    "  match self {",
    ...schema.errorCodes.map((code) => `    ${code} => "${code}"`),
    "  }",
    "}",
  ];
  for (const perm of schema.permissions) {
    lines.push("");
    lines.push("///|");
    lines.push(`pub const PERM_${toUpperSnake(perm)} : String = "${perm}"`);
  }

  for (const artifact of schema.artifacts) {
    const prefix = toUpperSnake(artifact.id);
    const cmds = schema.commands[artifact.id] ?? [];
    for (const cmd of cmds) {
      lines.push("");
      lines.push("///|");
      lines.push(
        `pub const CMD_${prefix}_${toUpperSnake(cmd.name)} : String = "${cmd.name}"`,
      );
    }
  }

  lines.push("");
  return lines.join("\n");
}

function renderTypeScript(schema: SdkSchema): string {
  const lines: string[] = [
    "// Generated by tools/gen-sdk/gen.ts from schema.json. DO NOT EDIT.",
    "",
    `export const ABI_VERSION = ${schema.abiVersion} as const;`,
    `export const STAGING_BYTES = ${schema.stagingBytes} as const;`,
    "",
    "export const ERROR_CODES = [",
    ...schema.errorCodes.map((code) => `  "${code}",`),
    "] as const;",
    "",
    "export type ErrorCode = (typeof ERROR_CODES)[number];",
    "",
    "export const PERMISSION_FLAGS = [",
    ...schema.permissions.map((perm) => `  "${perm}",`),
    "] as const;",
    "",
    "export type PermissionFlag = (typeof PERMISSION_FLAGS)[number];",
    "",
    "export interface ArtifactDefinition {",
    "  readonly id: ArtifactId;",
    "  readonly moonPackage: string;",
    "  readonly wasmFile: string;",
    '  readonly kind: "headless" | "view" | "embedded" | "output";',
    '  readonly format: "docx" | "xlsx" | "pptx" | "pdf";',
    "  readonly exportPrefix: string;",
    "}",
    "",
    "export const ARTIFACT_IDS = [",
    ...schema.artifacts.map((artifact) => `  "${artifact.id}",`),
    "] as const;",
    "",
    "export type ArtifactId = (typeof ARTIFACT_IDS)[number];",
    "",
    "export const ARTIFACT_DEFINITIONS: Readonly<",
    "  Record<ArtifactId, ArtifactDefinition>",
    "> = {",
  ];

  for (const artifact of schema.artifacts) {
    const key = /^[a-zA-Z_$][a-zA-Z0-9_$]*$/.test(artifact.id)
      ? artifact.id
      : `"${artifact.id}"`;
    lines.push(`  ${key}: {`);
    lines.push(`    id: "${artifact.id}",`);
    lines.push(`    moonPackage: "${artifact.moonPackage}",`);
    lines.push(`    wasmFile: "${artifact.wasmFile}",`);
    lines.push(`    kind: "${artifact.kind}",`);
    lines.push(`    format: "${artifact.format}",`);
    lines.push(`    exportPrefix: "${artifact.exportPrefix}",`);
    lines.push("  },");
  }
  lines.push("};");
  lines.push("");

  for (const artifact of schema.artifacts) {
    const pascal = toPascal(artifact.id);
    const upper = toUpperSnake(artifact.id);
    const cmds = schema.commands[artifact.id] ?? [];
    const inline = `export const ${upper}_COMMANDS = [${cmds.map((cmd) => `"${cmd.name}"`).join(", ")}] as const;`;
    if (inline.length <= 80) {
      lines.push(inline);
    } else {
      lines.push(`export const ${upper}_COMMANDS = [`);
      for (const cmd of cmds) {
        lines.push(`  "${cmd.name}",`);
      }
      lines.push("] as const;");
    }
    lines.push("");
    lines.push(
      `export type ${pascal}Command = (typeof ${upper}_COMMANDS)[number];`,
    );
    lines.push("");
  }

  lines.push("export interface WireErrorPayload {");
  lines.push("  readonly code: ErrorCode;");
  lines.push("  readonly message: string;");
  lines.push("  readonly details?: unknown;");
  lines.push("}");
  lines.push("");
  lines.push("export type WireEnvelope<T> =");
  lines.push("  | { readonly ok: true; readonly value: T }");
  lines.push("  | { readonly ok: false; readonly error: WireErrorPayload };");
  lines.push("");
  lines.push("export interface BudgetInput {");
  lines.push("  readonly maxOps?: number;");
  lines.push("  readonly maxNodes?: number;");
  lines.push("  readonly maxBytes?: number;");
  lines.push("  readonly maxResources?: number;");
  lines.push("}");
  lines.push("");
  lines.push('export type SaveTargetKind = "copy" | "primary";');
  lines.push("");
  lines.push("export type SaveOutcomeKind =");
  lines.push('  "confirmed" | "failed" | "cancelled" | "stream_incomplete";');
  lines.push("");
  lines.push("export type SaveAckStatus =");
  lines.push('  "dirtyCleared" | "stillDirty" | "remainsClean" | "ignored";');
  lines.push("");
  lines.push("export interface SaveReceiptInput {");
  lines.push("  readonly receiptId: bigint | string | number;");
  lines.push("  readonly outcome: SaveOutcomeKind;");
  lines.push("  readonly reason?: string;");
  lines.push("  readonly bytesWritten?: number;");
  lines.push("  readonly totalBytes?: number;");
  lines.push("  readonly target?: SaveTargetKind;");
  lines.push("  readonly targetId?: string;");
  lines.push("  readonly requestVersion?: bigint | string | number;");
  lines.push("  readonly contentHash?: string;");
  lines.push("  readonly docId?: bigint | string | number;");
  lines.push("  readonly sourceId?: string;");
  lines.push("}");
  lines.push("");
  lines.push("export interface ConfirmSaveResult {");
  lines.push("  readonly status: SaveAckStatus;");
  lines.push("  readonly reason: string | null;");
  lines.push("  readonly isDirty: boolean;");
  lines.push("  readonly savedVersion: string | null;");
  lines.push("  readonly pendingCount: number;");
  lines.push("}");
  lines.push("");
  lines.push("export interface CancelSaveResult {");
  lines.push("  readonly cancelled: boolean;");
  lines.push("  readonly isDirty: boolean;");
  lines.push("  readonly savedVersion: string | null;");
  lines.push("  readonly pendingCount: number;");
  lines.push("}");
  lines.push("");
  lines.push("export interface SaveStatusResult {");
  lines.push("  readonly isDirty: boolean;");
  lines.push("  readonly savedVersion: string | null;");
  lines.push("  readonly pendingCount: number;");
  lines.push("  readonly versionId: string;");
  lines.push("}");
  lines.push("");
  lines.push("export interface SaveBinaryResponse {");
  lines.push("  readonly outputSlot: number;");
  lines.push("  readonly byteLength: number;");
  lines.push("  readonly sourceVersion: string;");
  lines.push("  readonly versionId?: string;");
  lines.push("  readonly requestSeq?: string;");
  lines.push("  readonly receiptId?: string;");
  lines.push("  readonly requestVersion?: string;");
  lines.push("  readonly target?: SaveTargetKind;");
  lines.push("  readonly targetId?: string;");
  lines.push("  readonly contentHash?: string;");
  lines.push("  readonly isDirty?: boolean;");
  lines.push("  readonly savedVersion?: string | null;");
  lines.push("  readonly incrementalSuffix?: boolean;");
  lines.push("}");
  lines.push("");
  lines.push("export interface SceneImageSlot {");
  lines.push("  readonly imgId: string;");
  lines.push("  readonly imgVer: string;");
  lines.push("  readonly width: number;");
  lines.push("  readonly height: number;");
  lines.push("  readonly outputSlot: number;");
  lines.push("  readonly byteLength: number;");
  lines.push("}");
  lines.push("");
  lines.push("export interface ProjectSceneResponse {");
  lines.push("  readonly outputSlot: number;");
  lines.push("  readonly byteLength: number;");
  lines.push("  readonly generation: string;");
  lines.push("  readonly docVersion: string;");
  lines.push("  readonly pageWidth?: number;");
  lines.push("  readonly pageHeight?: number;");
  lines.push("  readonly rotation?: number;");
  lines.push("  readonly images?: readonly SceneImageSlot[];");
  lines.push("}");
  lines.push("");
  lines.push("export interface SelectionRect {");
  lines.push("  readonly x: number;");
  lines.push("  readonly y: number;");
  lines.push("  readonly w: number;");
  lines.push("  readonly h: number;");
  lines.push("}");
  lines.push("");
  lines.push("export interface SelectionGeometryResponse {");
  lines.push("  readonly caretRect: SelectionRect;");
  lines.push("  readonly highlightRects: readonly SelectionRect[];");
  lines.push("  readonly pageIndex?: number;");
  lines.push("  readonly paragraphId?: string;");
  lines.push("  readonly sheetName?: string;");
  lines.push("  readonly coord?: string;");
  lines.push("  readonly cellRect?: SelectionRect;");
  lines.push("  readonly slideIndex?: number;");
  lines.push("  readonly slideId?: string;");
  lines.push("  readonly shapeId?: number;");
  lines.push("  readonly shapeRect?: SelectionRect;");
  lines.push("  readonly pageId?: string;");
  lines.push("  readonly rotation?: number;");
  lines.push("  readonly pageRect?: SelectionRect;");
  lines.push("}");
  lines.push("");

  return lines.join("\n");
}

function writeIfChanged(
  filePath: string,
  content: string,
  checkOnly: boolean,
): boolean {
  const existing = fs.existsSync(filePath)
    ? fs.readFileSync(filePath, "utf-8")
    : undefined;
  if (existing === content) {
    return false;
  }
  if (checkOnly) {
    throw new Error(
      `Generated file is out of date: ${path.relative(REPO_ROOT, filePath)}`,
    );
  }
  fs.mkdirSync(path.dirname(filePath), { recursive: true });
  fs.writeFileSync(filePath, content, "utf-8");
  return true;
}

const checkOnly = process.argv.includes("--check");
const schema = loadSchema();
const renderedMoon = renderMoonBit(schema);
const moonChanged = writeIfChanged(MOON_OUT_PATH, renderedMoon, checkOnly);
const tsChanged = writeIfChanged(
  TS_OUT_PATH,
  renderTypeScript(schema),
  checkOnly,
);
console.log(
  `gen-sdk: ${checkOnly ? "checked" : "generated"} (moon=${moonChanged ? "updated" : "unchanged"}, ts=${tsChanged ? "updated" : "unchanged"})`,
);
