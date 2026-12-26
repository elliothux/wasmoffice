import {
  encodeRgbaToPngWithLimits,
  validateFallbackPngWithLimits,
} from "./custom-objects-png.js";
import { DocumentError } from "@wasmoffice/wasm/abi/session";

export type CustomObjectFormat = "docx" | "xlsx" | "pptx" | "pdf";

/** Exact limits matching modules/formats/src/{docx,xlsx,pptx,pdf}/custom-objects-validate.mbt. */
export const CUSTOM_OBJECT_LIMITS = Object.freeze({
  maxCount: 256,
  maxIdBytes: 128,
  maxPayloadBytes: 262_144,
  maxSceneBytes: 131_072,
  maxSceneOps: 512,
  maxSceneDepth: 8,
  maxPngBytes: 16_777_216,
  maxPngDim: 8192,
  maxPixels: 16_777_216,
  maxCoord: 14_400,
  minSize: 0.1,
  maxRotation: 3600,
  maxTargetBytes: 256,
  maxAnchorBytes: 128,
  maxPathLen: 8192,
  maxTextBytes: 2048,
  maxFontFamilyBytes: 128,
  maxSceneCoord: 100_000,
  maxStrokeWidth: 1000,
  maxFontSize: 1000,
  minFontSize: 0.1,
});

export interface CustomObjectGeometry {
  readonly x: number;
  readonly y: number;
  readonly width: number;
  readonly height: number;
  readonly rotation?: number | undefined;
  readonly target?: string | undefined;
  readonly anchor?: string | undefined;
}

export interface CustomObjectGeometryInfo {
  readonly x: number;
  readonly y: number;
  readonly width: number;
  readonly height: number;
  readonly rotation: number;
  readonly target: string;
  readonly anchor: string;
}

export interface CustomObjectInfo {
  readonly pluginId: string;
  readonly namespace: string;
  readonly objectId: string;
  readonly version: string;
  readonly payloadJson: string;
  readonly geometry: CustomObjectGeometryInfo;
  readonly vectorScene?: unknown | undefined;
  readonly mediaPart: string;
  readonly widthPx: number;
  readonly heightPx: number;
}

export interface UpsertCustomObjectWireRequest {
  readonly revision: number;
  readonly pluginId: string;
  readonly namespace: string;
  readonly objectId: string;
  readonly version: string;
  readonly payloadJson: string;
  readonly geometry: CustomObjectGeometry;
  readonly vectorScene?: unknown | undefined;
  readonly bytes: Uint8Array;
}

export interface CustomObjectMutationResult {
  readonly revision: number;
  readonly contentRevision: number;
  readonly object: CustomObjectInfo;
  readonly objects: readonly CustomObjectInfo[];
}

export interface CustomObjectDeleteResult {
  readonly revision: number;
  readonly contentRevision: number;
  readonly deleted: boolean;
  readonly objectId: string;
  readonly objects: readonly CustomObjectInfo[];
}

export type VectorSceneRectOp = {
  readonly op: "rect";
  readonly x: number;
  readonly y: number;
  readonly width: number;
  readonly height: number;
  readonly fill?: string | undefined;
  readonly stroke?: string | undefined;
  readonly strokeWidth?: number | undefined;
  readonly opacity?: number | undefined;
  readonly rx?: number | undefined;
  readonly ry?: number | undefined;
};
export type VectorSceneCircleOp = {
  readonly op: "circle";
  readonly cx: number;
  readonly cy: number;
  readonly r: number;
  readonly fill?: string | undefined;
  readonly stroke?: string | undefined;
  readonly strokeWidth?: number | undefined;
  readonly opacity?: number | undefined;
};
export type VectorSceneLineOp = {
  readonly op: "line";
  readonly x1: number;
  readonly y1: number;
  readonly x2: number;
  readonly y2: number;
  readonly stroke?: string | undefined;
  readonly strokeWidth?: number | undefined;
  readonly opacity?: number | undefined;
};
export type VectorScenePathOp = {
  readonly op: "path";
  readonly d: string;
  readonly fill?: string | undefined;
  readonly stroke?: string | undefined;
  readonly strokeWidth?: number | undefined;
  readonly opacity?: number | undefined;
};
export type VectorSceneTextOp = {
  readonly op: "text";
  readonly text: string;
  readonly x: number;
  readonly y: number;
  readonly fontSize?: number | undefined;
  readonly fill?: string | undefined;
  readonly opacity?: number | undefined;
  readonly fontFamily?: string | undefined;
};
export type VectorSceneGroupOp = {
  readonly op: "group";
  readonly children: readonly VectorSceneOp[];
  readonly x?: number | undefined;
  readonly y?: number | undefined;
  readonly opacity?: number | undefined;
};
export type VectorSceneOp =
  | VectorSceneRectOp
  | VectorSceneCircleOp
  | VectorSceneLineOp
  | VectorScenePathOp
  | VectorSceneTextOp
  | VectorSceneGroupOp;

export interface CustomObjectEditContext {
  readonly format: CustomObjectFormat;
  readonly revision: number;
  readonly signal?: AbortSignal | undefined;
}

export interface CustomObjectEditResult {
  readonly version?: string | undefined;
  readonly payloadJson: string;
  readonly geometry?: CustomObjectGeometry | undefined;
  readonly vectorScene?: readonly VectorSceneOp[] | undefined;
  readonly fallbackPng?: Uint8Array | undefined;
}

export interface CustomObjectPlugin {
  readonly pluginId: string;
  readonly namespace: string;
  readonly version: string;
  readonly displayName?: string | undefined;
  readonly supportedFormats?: readonly CustomObjectFormat[] | undefined;
  renderFallback(
    payloadJson: string,
    widthPx: number,
    heightPx: number,
  ): Uint8Array | Promise<Uint8Array>;
  renderVectorScene?(
    payloadJson: string,
    width: number,
    height: number,
  ): readonly VectorSceneOp[] | undefined;
  edit(
    object: CustomObjectInfo,
    context: CustomObjectEditContext,
  ): CustomObjectEditResult | null | Promise<CustomObjectEditResult | null>;
}

export interface CustomObjectCommandQueue {
  enqueue<T>(operation: () => Promise<T>): Promise<T>;
}

export interface CustomObjectSessionAdapter {
  readonly format: CustomObjectFormat;
  getRevision(): number;
  listCustomObjects(namespace?: string): Promise<readonly CustomObjectInfo[]>;
  upsertCustomObject(
    input: UpsertCustomObjectWireRequest,
  ): Promise<CustomObjectMutationResult>;
  deleteCustomObject(input: {
    readonly revision: number;
    readonly namespace: string;
    readonly objectId: string;
  }): Promise<CustomObjectDeleteResult>;
  duplicateCustomObject(input: {
    readonly revision: number;
    readonly namespace: string;
    readonly objectId: string;
    readonly newObjectId?: string | undefined;
    readonly offsetX?: number | undefined;
    readonly offsetY?: number | undefined;
  }): Promise<CustomObjectMutationResult>;
}

export type CustomObjectDoubleClickOutcome =
  | { readonly status: "updated"; readonly result: CustomObjectMutationResult }
  | {
      readonly status: "cancelled";
      readonly namespace: string;
      readonly objectId: string;
    }
  | {
      readonly status: "missing-plugin";
      readonly namespace: string;
      readonly objectId: string;
    };

const utf8Encoder = new TextEncoder();
const pathChars = new Set("MmLlHhVvCcSsQqTtAaZz0123456789.,+- \t\r\n");
const allowedSceneProps: Readonly<Record<string, ReadonlySet<string>>> = {
  rect: new Set([
    "op",
    "x",
    "y",
    "width",
    "height",
    "fill",
    "stroke",
    "strokeWidth",
    "opacity",
    "rx",
    "ry",
  ]),
  circle: new Set([
    "op",
    "cx",
    "cy",
    "r",
    "fill",
    "stroke",
    "strokeWidth",
    "opacity",
  ]),
  line: new Set([
    "op",
    "x1",
    "y1",
    "x2",
    "y2",
    "stroke",
    "strokeWidth",
    "opacity",
  ]),
  path: new Set(["op", "d", "fill", "stroke", "strokeWidth", "opacity"]),
  text: new Set([
    "op",
    "text",
    "x",
    "y",
    "fontSize",
    "fill",
    "opacity",
    "fontFamily",
  ]),
  group: new Set(["op", "children", "x", "y", "opacity"]),
};

const customObjectError = (
  code: "invalid-operation" | "limit-exceeded" | "invalid-image",
  message: string,
): DocumentError => new DocumentError(code, message, "", -1);
const utf8Length = (value: string): number =>
  utf8Encoder.encode(value).byteLength;
const isPlainRecord = (value: unknown): value is Record<string, unknown> =>
  typeof value === "object" && value !== null && !Array.isArray(value);
const isIdChar = (code: number): boolean =>
  (code >= 48 && code <= 57) ||
  (code >= 65 && code <= 90) ||
  (code >= 97 && code <= 122) ||
  code === 45 ||
  code === 46 ||
  code === 58 ||
  code === 95;
const isHexDigit = (code: number): boolean =>
  (code >= 48 && code <= 57) ||
  (code >= 65 && code <= 70) ||
  (code >= 97 && code <= 102);

function hasForbiddenRef(value: string): boolean {
  const lower = value.toLowerCase();
  return (
    lower.includes("javascript:") ||
    lower.includes("vbscript:") ||
    lower.includes("http://") ||
    lower.includes("https://") ||
    lower.includes("data:") ||
    lower.includes("file:") ||
    lower.includes("url(") ||
    lower.includes("<script")
  );
}

function isValidXmlText(text: string): boolean {
  for (let i = 0; i < text.length; i++) {
    const code = text.charCodeAt(i);
    if (
      (code < 0x20 && code !== 0x09 && code !== 0x0a && code !== 0x0d) ||
      code === 0xfffe ||
      code === 0xffff
    )
      return false;
    if (code >= 0xd800 && code <= 0xdbff) {
      const next = text.charCodeAt(i + 1);
      if (Number.isNaN(next) || next < 0xdc00 || next > 0xdfff) return false;
      i++;
    } else if (code >= 0xdc00 && code <= 0xdfff) {
      return false;
    }
  }
  return true;
}

function checkTextField(
  value: string,
  maxBytes: number,
  allowEmpty: boolean,
  allowWs: boolean,
  label: string,
): void {
  if ((!allowEmpty && !value.length) || utf8Length(value) > maxBytes) {
    throw customObjectError(
      "limit-exceeded",
      `${label} exceeds byte budget or is empty`,
    );
  }
  for (let i = 0; i < value.length; i++) {
    const code = value.charCodeAt(i);
    if (code < 32 || code === 127) {
      if (allowWs && (code === 9 || code === 10)) continue;
      throw customObjectError(
        "invalid-operation",
        `${label} contains unsupported control characters`,
      );
    }
  }
}

function checkFiniteRange(
  value: unknown,
  min: number,
  max: number,
  label: string,
): number {
  if (
    typeof value !== "number" ||
    !Number.isFinite(value) ||
    value < min ||
    value > max
  ) {
    throw customObjectError("invalid-operation", `${label} is out of bounds`);
  }
  return value;
}

export function validateCustomObjectId(value: string, label: string): void {
  if (!value.length || utf8Length(value) > CUSTOM_OBJECT_LIMITS.maxIdBytes) {
    throw customObjectError(
      "invalid-operation",
      `${label} must be 1..128 ASCII identifier bytes`,
    );
  }
  for (let i = 0; i < value.length; i++) {
    if (!isIdChar(value.charCodeAt(i))) {
      throw customObjectError(
        "invalid-operation",
        `${label} must be 1..128 ASCII identifier bytes`,
      );
    }
  }
}

export function validateCustomObjectPayloadJson(payloadJson: string): void {
  if (utf8Length(payloadJson) > CUSTOM_OBJECT_LIMITS.maxPayloadBytes) {
    throw customObjectError(
      "limit-exceeded",
      "Custom object payloadJson exceeds 262144 bytes",
    );
  }
  if (!isValidXmlText(payloadJson)) {
    throw customObjectError(
      "invalid-operation",
      "Custom object payloadJson contains invalid XML characters",
    );
  }
  try {
    JSON.parse(payloadJson);
  } catch {
    throw customObjectError(
      "invalid-operation",
      "Custom object payloadJson must be valid JSON",
    );
  }
}

export function validateCustomObjectGeometry(
  geometry: CustomObjectGeometry,
): void {
  const maxC = CUSTOM_OBJECT_LIMITS.maxCoord;
  checkFiniteRange(geometry.x, -maxC, maxC, "geometry.x");
  checkFiniteRange(geometry.y, -maxC, maxC, "geometry.y");
  checkFiniteRange(
    geometry.width,
    CUSTOM_OBJECT_LIMITS.minSize,
    maxC,
    "geometry.width",
  );
  checkFiniteRange(
    geometry.height,
    CUSTOM_OBJECT_LIMITS.minSize,
    maxC,
    "geometry.height",
  );
  if (geometry.rotation !== undefined) {
    checkFiniteRange(
      geometry.rotation,
      -CUSTOM_OBJECT_LIMITS.maxRotation,
      CUSTOM_OBJECT_LIMITS.maxRotation,
      "geometry.rotation",
    );
  }
  if (geometry.target !== undefined)
    checkTextField(
      geometry.target,
      CUSTOM_OBJECT_LIMITS.maxTargetBytes,
      true,
      false,
      "geometry.target",
    );
  if (geometry.anchor !== undefined)
    checkTextField(
      geometry.anchor,
      CUSTOM_OBJECT_LIMITS.maxAnchorBytes,
      true,
      false,
      "geometry.anchor",
    );
}

function checkColor(value: unknown, label: string): void {
  if (typeof value !== "string")
    throw customObjectError(
      "invalid-operation",
      `${label} must be a hex color string`,
    );
  if (value.toLowerCase() === "none") return;
  const len = value.length;
  if (
    (len !== 4 && len !== 5 && len !== 7 && len !== 9) ||
    !value.startsWith("#")
  ) {
    throw customObjectError(
      "invalid-operation",
      `${label} must be a valid hex color`,
    );
  }
  for (let i = 1; i < len; i++) {
    if (!isHexDigit(value.charCodeAt(i)))
      throw customObjectError(
        "invalid-operation",
        `${label} must be a valid hex color`,
      );
  }
}

function checkPathD(value: unknown): void {
  if (
    typeof value !== "string" ||
    !value.length ||
    value.length > CUSTOM_OBJECT_LIMITS.maxPathLen
  ) {
    throw customObjectError(
      "invalid-operation",
      "vectorScene path.d must be 1..8192 chars",
    );
  }
  if (hasForbiddenRef(value))
    throw customObjectError(
      "invalid-operation",
      "vectorScene path.d contains forbidden reference",
    );
  for (let i = 0; i < value.length; i++) {
    if (!pathChars.has(value[i]!))
      throw customObjectError(
        "invalid-operation",
        "vectorScene path.d contains disallowed characters",
      );
  }
}

function validateSceneOps(
  items: readonly unknown[],
  depth: number,
  counter: { value: number },
): void {
  if (depth > CUSTOM_OBJECT_LIMITS.maxSceneDepth) {
    throw customObjectError(
      "limit-exceeded",
      "vectorScene nesting depth exceeds limit",
    );
  }
  const bound = CUSTOM_OBJECT_LIMITS.maxSceneCoord;
  for (const item of items) {
    if (++counter.value > CUSTOM_OBJECT_LIMITS.maxSceneOps) {
      throw customObjectError(
        "limit-exceeded",
        "vectorScene op count exceeds limit",
      );
    }
    if (!isPlainRecord(item) || typeof item["op"] !== "string") {
      throw customObjectError(
        "invalid-operation",
        "vectorScene entry requires string op",
      );
    }
    const kind = item["op"];
    const allowed = allowedSceneProps[kind];
    if (!allowed)
      throw customObjectError(
        "invalid-operation",
        `Unsupported vectorScene op: ${kind}`,
      );
    for (const [key, value] of Object.entries(item)) {
      if (!allowed.has(key))
        throw customObjectError(
          "invalid-operation",
          `Disallowed vectorScene property '${key}' on op '${kind}'`,
        );
      if (typeof value === "string" && hasForbiddenRef(value)) {
        throw customObjectError(
          "invalid-operation",
          `vectorScene property '${key}' contains forbidden script or URL reference`,
        );
      }
    }
    if (item["fill"] !== undefined)
      checkColor(item["fill"], "vectorScene.fill");
    if (item["stroke"] !== undefined)
      checkColor(item["stroke"], "vectorScene.stroke");
    if (item["strokeWidth"] !== undefined)
      checkFiniteRange(
        item["strokeWidth"],
        0,
        CUSTOM_OBJECT_LIMITS.maxStrokeWidth,
        "vectorScene.strokeWidth",
      );
    if (item["opacity"] !== undefined)
      checkFiniteRange(item["opacity"], 0, 1, "vectorScene.opacity");
    if (kind === "rect") {
      checkFiniteRange(item["x"], -bound, bound, "rect.x");
      checkFiniteRange(item["y"], -bound, bound, "rect.y");
      checkFiniteRange(item["width"], 0, bound, "rect.width");
      checkFiniteRange(item["height"], 0, bound, "rect.height");
      if (item["rx"] !== undefined)
        checkFiniteRange(item["rx"], 0, bound, "rect.rx");
      if (item["ry"] !== undefined)
        checkFiniteRange(item["ry"], 0, bound, "rect.ry");
    } else if (kind === "circle") {
      checkFiniteRange(item["cx"], -bound, bound, "circle.cx");
      checkFiniteRange(item["cy"], -bound, bound, "circle.cy");
      checkFiniteRange(item["r"], 0, bound, "circle.r");
    } else if (kind === "line") {
      checkFiniteRange(item["x1"], -bound, bound, "line.x1");
      checkFiniteRange(item["y1"], -bound, bound, "line.y1");
      checkFiniteRange(item["x2"], -bound, bound, "line.x2");
      checkFiniteRange(item["y2"], -bound, bound, "line.y2");
    } else if (kind === "path") {
      checkPathD(item["d"]);
    } else if (kind === "text") {
      if (typeof item["text"] !== "string")
        throw customObjectError(
          "invalid-operation",
          "vectorScene text requires string text",
        );
      checkTextField(
        item["text"],
        CUSTOM_OBJECT_LIMITS.maxTextBytes,
        true,
        true,
        "text.text",
      );
      checkFiniteRange(item["x"], -bound, bound, "text.x");
      checkFiniteRange(item["y"], -bound, bound, "text.y");
      if (item["fontSize"] !== undefined)
        checkFiniteRange(
          item["fontSize"],
          CUSTOM_OBJECT_LIMITS.minFontSize,
          CUSTOM_OBJECT_LIMITS.maxFontSize,
          "text.fontSize",
        );
      if (item["fontFamily"] !== undefined) {
        if (typeof item["fontFamily"] !== "string")
          throw customObjectError(
            "invalid-operation",
            "vectorScene text.fontFamily must be a string",
          );
        checkTextField(
          item["fontFamily"],
          CUSTOM_OBJECT_LIMITS.maxFontFamilyBytes,
          false,
          false,
          "text.fontFamily",
        );
      }
    } else if (kind === "group") {
      if (item["x"] !== undefined)
        checkFiniteRange(item["x"], -bound, bound, "group.x");
      if (item["y"] !== undefined)
        checkFiniteRange(item["y"], -bound, bound, "group.y");
      if (!Array.isArray(item["children"]))
        throw customObjectError(
          "invalid-operation",
          "vectorScene group requires children array",
        );
      validateSceneOps(item["children"], depth + 1, counter);
    }
  }
}

export function validateVectorScene(scene: unknown): void {
  if (scene === undefined) return;
  const encoded = JSON.stringify(scene);
  if (typeof encoded !== "string")
    throw customObjectError(
      "invalid-operation",
      "vectorScene must be JSON serializable",
    );
  if (utf8Length(encoded) > CUSTOM_OBJECT_LIMITS.maxSceneBytes) {
    throw customObjectError(
      "limit-exceeded",
      "vectorScene exceeds 131072 serialized bytes",
    );
  }
  if (!isValidXmlText(encoded))
    throw customObjectError(
      "invalid-operation",
      "vectorScene contains invalid XML characters",
    );
  if (!Array.isArray(scene))
    throw customObjectError(
      "invalid-operation",
      "vectorScene must be a JSON array",
    );
  validateSceneOps(scene, 1, { value: 0 });
}

export function validateFallbackPng(bytes: Uint8Array): {
  readonly width: number;
  readonly height: number;
} {
  return validateFallbackPngWithLimits(bytes, CUSTOM_OBJECT_LIMITS);
}

/** Pure TypeScript RGBA-to-PNG encoder using stored zlib blocks; works without Canvas or Node zlib. */
export function encodeRgbaToPng(
  width: number,
  height: number,
  rgba: Uint8Array,
): Uint8Array {
  return encodeRgbaToPngWithLimits(width, height, rgba, CUSTOM_OBJECT_LIMITS);
}

/** Manages custom object plugins keyed by namespace and funnels edits through atomic command queues. */
export class CustomObjectHost {
  private readonly plugins = new Map<string, CustomObjectPlugin>();

  register(plugin: CustomObjectPlugin): () => void {
    validateCustomObjectId(plugin.pluginId, "pluginId");
    validateCustomObjectId(plugin.namespace, "namespace");
    validateCustomObjectId(plugin.version, "version");
    const existing = this.plugins.get(plugin.namespace);
    if (existing) {
      throw customObjectError(
        "invalid-operation",
        existing.pluginId === plugin.pluginId
          ? `Custom object namespace ${plugin.namespace} is already registered`
          : `Custom object namespace ${plugin.namespace} conflicts with plugin ${existing.pluginId}`,
      );
    }
    this.plugins.set(plugin.namespace, plugin);
    let active = true;
    return () => {
      if (!active) return;
      active = false;
      this.unregister(plugin.namespace, plugin.pluginId);
    };
  }

  unregister(namespace: string, pluginId?: string): boolean {
    const existing = this.plugins.get(namespace);
    if (!existing) return false;
    if (pluginId !== undefined && existing.pluginId !== pluginId) {
      throw customObjectError(
        "invalid-operation",
        `Cannot unregister namespace ${namespace} owned by ${existing.pluginId}`,
      );
    }
    return this.plugins.delete(namespace);
  }

  getPlugin(namespace: string): CustomObjectPlugin | undefined {
    return this.plugins.get(namespace);
  }
  listPlugins(): readonly CustomObjectPlugin[] {
    return Array.from(this.plugins.values());
  }

  async upsertObject(
    adapter: CustomObjectSessionAdapter,
    queue: CustomObjectCommandQueue,
    input: Omit<UpsertCustomObjectWireRequest, "revision">,
  ): Promise<CustomObjectMutationResult> {
    const owner = this.plugins.get(input.namespace);
    if (owner) this.assertPluginSupports(owner, input.pluginId, adapter.format);
    validateCustomObjectId(input.pluginId, "pluginId");
    validateCustomObjectId(input.namespace, "namespace");
    validateCustomObjectId(input.objectId, "objectId");
    validateCustomObjectId(input.version, "version");
    validateCustomObjectPayloadJson(input.payloadJson);
    validateCustomObjectGeometry(input.geometry);
    validateVectorScene(input.vectorScene);
    validateFallbackPng(input.bytes);
    return queue.enqueue(() =>
      adapter.upsertCustomObject({ ...input, revision: adapter.getRevision() }),
    );
  }

  async handleDoubleClick(
    object: CustomObjectInfo,
    adapter: CustomObjectSessionAdapter,
    queue: CustomObjectCommandQueue,
    context?: { readonly signal?: AbortSignal | undefined },
  ): Promise<CustomObjectDoubleClickOutcome> {
    const plugin = this.plugins.get(object.namespace);
    if (!plugin)
      return {
        status: "missing-plugin",
        namespace: object.namespace,
        objectId: object.objectId,
      };
    this.assertPluginSupports(plugin, object.pluginId, adapter.format);
    const editResult = await plugin.edit(object, {
      format: adapter.format,
      revision: adapter.getRevision(),
      ...(context?.signal ? { signal: context.signal } : {}),
    });
    context?.signal?.throwIfAborted();
    if (editResult === null)
      return {
        status: "cancelled",
        namespace: object.namespace,
        objectId: object.objectId,
      };
    const geometry: CustomObjectGeometry =
      editResult.geometry ?? object.geometry;
    const version = editResult.version ?? plugin.version;
    validateCustomObjectId(version, "version");
    validateCustomObjectPayloadJson(editResult.payloadJson);
    validateCustomObjectGeometry(geometry);
    const vectorScene =
      editResult.vectorScene !== undefined
        ? editResult.vectorScene
        : plugin.renderVectorScene?.(
            editResult.payloadJson,
            geometry.width,
            geometry.height,
          );
    validateVectorScene(vectorScene);
    const fallbackPng =
      editResult.fallbackPng ??
      (await plugin.renderFallback(
        editResult.payloadJson,
        Math.max(1, Math.round(object.widthPx || geometry.width)),
        Math.max(1, Math.round(object.heightPx || geometry.height)),
      ));
    context?.signal?.throwIfAborted();
    validateFallbackPng(fallbackPng);
    const result = await queue.enqueue(() => {
      context?.signal?.throwIfAborted();
      return adapter.upsertCustomObject({
        revision: adapter.getRevision(),
        pluginId: plugin.pluginId,
        namespace: plugin.namespace,
        objectId: object.objectId,
        version,
        payloadJson: editResult.payloadJson,
        geometry,
        ...(vectorScene !== undefined ? { vectorScene } : {}),
        bytes: fallbackPng,
      });
    });
    return { status: "updated", result };
  }

  private assertPluginSupports(
    plugin: CustomObjectPlugin,
    pluginId: string,
    format: CustomObjectFormat,
  ): void {
    if (plugin.pluginId !== pluginId) {
      throw customObjectError(
        "invalid-operation",
        `Plugin ${pluginId} cannot write custom object namespace ${plugin.namespace} owned by ${plugin.pluginId}`,
      );
    }
    if (plugin.supportedFormats && !plugin.supportedFormats.includes(format)) {
      throw customObjectError(
        "invalid-operation",
        `Custom object plugin ${plugin.pluginId} does not support format ${format}`,
      );
    }
  }
}
