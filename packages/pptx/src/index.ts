import {
  WasmOfficeError,
  buildConfirmSaveCommand,
  buildSaveCommand,
  createArtifactSession,
  expectBoolean,
  expectNullableString,
  expectNumber,
  expectRecord,
  expectString,
  expectStringArray,
  parseCancelSaveResult,
  parseConfirmSaveResult,
  parseSaveStatusResult,
  parseSaveWireMeta,
  toWireUint64,
  unwrapEnvelope,
  type AbortSignalLike,
  type BudgetInput,
  type CancelSaveResult,
  type ConfirmSaveResult,
  type PermissionFlag,
  type SaveReceiptInput,
  type SaveStatusResult,
  type SaveTargetKind,
  type SessionBinding,
  type WasmSource,
} from "@wasmoffice/wasm";
import {
  parseDeleteSlideResult,
  parsePictureStyle,
  parsePptxTable,
  parseSlideMutationResult,
  toSignedInt64Wire,
  type PptxDeleteSlideResult,
  type PptxPictureStyle,
  type PptxPictureStylePatch,
  type PptxSlideMutationResult,
  type PptxTableInfo,
} from "./slide-ops.js";

export type {
  PptxDeleteSlideResult,
  PptxPictureStyle,
  PptxPictureStylePatch,
  PptxSlideMutationResult,
  PptxTableInfo,
};

export interface ShapeBoundsEmu {
  readonly x: string;
  readonly y: string;
  readonly cx: string;
  readonly cy: string;
}

export interface PptxShapeInfo {
  readonly shapeId: number;
  readonly name: string;
  readonly kind: string;
  readonly paragraphs: string[];
  readonly boundsEmu: ShapeBoundsEmu;
  readonly isSmartArt: boolean;
  readonly hasMceFallback: boolean;
  readonly pictureStyle: PptxPictureStyle | null;
  readonly table: PptxTableInfo | null;
}

export interface PptxSlideShapesResult {
  readonly slideId: string | null;
  readonly shapes: PptxShapeInfo[];
}

export interface OpenPptxOptions {
  readonly wasm: WasmSource;
  readonly sourceId?: string;
  readonly sourceVersion?: bigint | string | number;
  readonly docId?: bigint | string | number;
  readonly permissions?: readonly PermissionFlag[];
  readonly budget?: BudgetInput;
  readonly signal?: AbortSignalLike;
}

export interface PptxEditOptions {
  readonly permissions?: readonly PermissionFlag[];
  readonly budget?: BudgetInput;
  readonly signal?: AbortSignalLike;
}

export interface PptxSaveOptions {
  readonly expectedSourceVersion?: bigint | string | number;
  readonly target?: SaveTargetKind;
  readonly targetId?: string;
  readonly trackReceipt?: boolean;
  readonly signal?: AbortSignalLike;
}

export interface PptxMutationResult {
  readonly versionId: string;
  readonly isDirty: boolean;
  readonly canUndo: boolean;
  readonly canRedo: boolean;
}

export interface PptxHistoryResult extends PptxMutationResult {
  readonly changed: boolean;
}

export interface PptxSaveResult {
  readonly bytes: Uint8Array;
  readonly sourceVersion: string;
  readonly versionId: string;
  readonly requestVersion: string;
  readonly requestSeq: string;
  readonly receiptId: string;
  readonly target: SaveTargetKind;
  readonly targetId: string;
  readonly contentHash: string;
  readonly isDirty: boolean;
  readonly savedVersion: string | null;
}

function parseShape(raw: unknown): PptxShapeInfo {
  const obj = expectRecord(raw, "shape");
  const bounds = expectRecord(obj["boundsEmu"], "shape.boundsEmu");
  return {
    shapeId: expectNumber(obj, "shapeId"),
    name: expectString(obj, "name"),
    kind: expectString(obj, "kind"),
    paragraphs: expectStringArray(obj, "paragraphs"),
    boundsEmu: {
      x: expectString(bounds, "x"),
      y: expectString(bounds, "y"),
      cx: expectString(bounds, "cx"),
      cy: expectString(bounds, "cy"),
    },
    isSmartArt: expectBoolean(obj, "isSmartArt"),
    hasMceFallback: expectBoolean(obj, "hasMceFallback"),
    pictureStyle: parsePictureStyle(obj["pictureStyle"]),
    table: parsePptxTable(obj["table"]),
  };
}

function parseMutationResult(raw: unknown): PptxMutationResult {
  const obj = expectRecord(raw, "mutation result");
  return {
    versionId: expectString(obj, "versionId"),
    isDirty: expectBoolean(obj, "isDirty"),
    canUndo: expectBoolean(obj, "canUndo"),
    canRedo: expectBoolean(obj, "canRedo"),
  };
}

export class PptxSession {
  readonly docId: string;
  readonly sourceId: string;
  readonly sourceVersion: string;
  private version: string;
  private dirty = false;
  private confirmedVersion: string | null = null;
  private readonly binding: SessionBinding;
  private closed = false;

  private constructor(
    binding: SessionBinding,
    meta: {
      docId: string;
      sourceId: string;
      sourceVersion: string;
      versionId: string;
    },
  ) {
    this.binding = binding;
    this.docId = meta.docId;
    this.sourceId = meta.sourceId;
    this.sourceVersion = meta.sourceVersion;
    this.version = meta.versionId;
  }

  static async open(
    bytes: Uint8Array,
    options: OpenPptxOptions,
  ): Promise<PptxSession> {
    const binding = await createArtifactSession(
      "pptx",
      options.wasm,
      options.signal,
    );
    const scope = binding.createCancelScope(options.signal);
    try {
      const inputs = binding.packInputs([bytes], options.signal);
      const req: Record<string, unknown> = {
        command: "open",
        bytesSlot: 0,
        cancelId: scope.cancelId,
      };
      if (options.sourceId !== undefined) req["sourceId"] = options.sourceId;
      if (options.sourceVersion !== undefined) {
        req["sourceVersion"] = toWireUint64(options.sourceVersion);
      }
      if (options.docId !== undefined)
        req["docId"] = toWireUint64(options.docId);
      if (options.permissions !== undefined) {
        req["permissions"] = options.permissions;
      }
      if (options.budget !== undefined) req["budget"] = options.budget;
      const value = expectRecord(
        unwrapEnvelope(binding.call(JSON.stringify(req), inputs)),
        "pptx.open",
      );
      return new PptxSession(binding, {
        docId: expectString(value, "docId"),
        sourceId: expectString(value, "sourceId"),
        sourceVersion: expectString(value, "sourceVersion"),
        versionId: expectString(value, "versionId"),
      });
    } catch (err) {
      binding.close();
      throw err;
    } finally {
      scope.dispose();
    }
  }

  get versionId(): string {
    return this.version;
  }

  get isDirty(): boolean {
    return this.dirty;
  }

  get savedVersion(): string | null {
    return this.confirmedVersion;
  }

  get isClosed(): boolean {
    return this.closed;
  }

  private emptyInputs() {
    return this.binding.exports.abi_new_inputs();
  }

  private mutate(
    req: Record<string, unknown>,
    options: PptxEditOptions | undefined,
  ): PptxMutationResult {
    const scope = this.binding.createCancelScope(options?.signal);
    try {
      const payload: Record<string, unknown> = {
        ...req,
        cancelId: scope.cancelId,
      };
      if (options?.permissions !== undefined) {
        payload["permissions"] = options.permissions;
      }
      if (options?.budget !== undefined) payload["budget"] = options.budget;
      const result = parseMutationResult(
        unwrapEnvelope(
          this.binding.call(JSON.stringify(payload), this.emptyInputs()),
        ),
      );
      this.version = result.versionId;
      this.dirty = result.isDirty;
      return result;
    } finally {
      scope.dispose();
    }
  }

  slideCount(): number {
    const value = expectRecord(
      unwrapEnvelope(
        this.binding.call(
          JSON.stringify({ command: "slide_count" }),
          this.emptyInputs(),
        ),
      ),
      "pptx.slide_count",
    );
    return expectNumber(value, "count");
  }

  slideShapes(slideIndex: number): PptxSlideShapesResult {
    const value = expectRecord(
      unwrapEnvelope(
        this.binding.call(
          JSON.stringify({ command: "slide_shapes", slideIndex }),
          this.emptyInputs(),
        ),
      ),
      "pptx.slide_shapes",
    );
    const rawShapes = value["shapes"];
    if (!Array.isArray(rawShapes)) {
      throw new WasmOfficeError("Corruption", "Expected array field 'shapes'");
    }
    return {
      slideId: expectNullableString(value, "slideId"),
      shapes: rawShapes.map(parseShape),
    };
  }

  setShapeText(
    slideId: bigint | string | number,
    shapeId: number,
    paragraphs: readonly string[],
    options?: PptxEditOptions,
  ): PptxMutationResult {
    return this.mutate(
      {
        command: "set_shape_text",
        slideId: toWireUint64(slideId),
        shapeId,
        paragraphs,
      },
      options,
    );
  }

  deleteShape(
    slideId: bigint | string | number,
    shapeId: number,
    options?: PptxEditOptions,
  ): PptxMutationResult {
    return this.mutate(
      {
        command: "delete_shape",
        slideId: toWireUint64(slideId),
        shapeId,
      },
      options,
    );
  }

  setThemeColor(
    slot: string,
    r: number,
    g: number,
    b: number,
    options?: PptxEditOptions,
  ): PptxMutationResult {
    return this.mutate({ command: "set_theme_color", slot, r, g, b }, options);
  }

  availableLayouts(): string[] {
    const value = expectRecord(
      unwrapEnvelope(
        this.binding.call(
          JSON.stringify({ command: "available_layouts" }),
          this.emptyInputs(),
        ),
      ),
      "pptx.available_layouts",
    );
    return expectStringArray(value, "layouts");
  }

  addSlide(
    params?: {
      readonly layoutPart?: string | null;
      readonly insertAt?: number | null;
    },
    options?: PptxEditOptions,
  ): PptxSlideMutationResult {
    const scope = this.binding.createCancelScope(options?.signal);
    try {
      const payload: Record<string, unknown> = {
        command: "add_slide",
        cancelId: scope.cancelId,
      };
      if (params?.layoutPart !== undefined) {
        payload["layoutPart"] = params.layoutPart;
      }
      if (params?.insertAt !== undefined) payload["insertAt"] = params.insertAt;
      if (options?.permissions !== undefined) {
        payload["permissions"] = options.permissions;
      }
      if (options?.budget !== undefined) payload["budget"] = options.budget;
      const result = parseSlideMutationResult(
        unwrapEnvelope(
          this.binding.call(JSON.stringify(payload), this.emptyInputs()),
        ),
        "pptx.add_slide",
      );
      this.version = result.versionId;
      this.dirty = result.isDirty;
      return result;
    } finally {
      scope.dispose();
    }
  }

  duplicateSlide(
    slideId: bigint | string | number,
    insertAt?: number | null,
    options?: PptxEditOptions,
  ): PptxSlideMutationResult {
    const scope = this.binding.createCancelScope(options?.signal);
    try {
      const payload: Record<string, unknown> = {
        command: "duplicate_slide",
        slideId: toWireUint64(slideId),
        cancelId: scope.cancelId,
      };
      if (insertAt !== undefined) payload["insertAt"] = insertAt;
      if (options?.permissions !== undefined) {
        payload["permissions"] = options.permissions;
      }
      if (options?.budget !== undefined) payload["budget"] = options.budget;
      const result = parseSlideMutationResult(
        unwrapEnvelope(
          this.binding.call(JSON.stringify(payload), this.emptyInputs()),
        ),
        "pptx.duplicate_slide",
      );
      this.version = result.versionId;
      this.dirty = result.isDirty;
      return result;
    } finally {
      scope.dispose();
    }
  }

  moveSlide(
    slideId: bigint | string | number,
    toIndex: number,
    options?: PptxEditOptions,
  ): PptxMutationResult {
    return this.mutate(
      { command: "move_slide", slideId: toWireUint64(slideId), toIndex },
      options,
    );
  }

  deleteSlide(
    slideId: bigint | string | number,
    options?: PptxEditOptions,
  ): PptxDeleteSlideResult {
    const scope = this.binding.createCancelScope(options?.signal);
    try {
      const payload: Record<string, unknown> = {
        command: "delete_slide",
        slideId: toWireUint64(slideId),
        cancelId: scope.cancelId,
      };
      if (options?.permissions !== undefined) {
        payload["permissions"] = options.permissions;
      }
      if (options?.budget !== undefined) payload["budget"] = options.budget;
      const result = parseDeleteSlideResult(
        unwrapEnvelope(
          this.binding.call(JSON.stringify(payload), this.emptyInputs()),
        ),
        "pptx.delete_slide",
      );
      this.version = result.versionId;
      this.dirty = result.isDirty;
      return result;
    } finally {
      scope.dispose();
    }
  }

  editShapeBounds(
    slideId: bigint | string | number,
    shapeId: number,
    bounds: {
      readonly x: bigint | string | number;
      readonly y: bigint | string | number;
      readonly cx: bigint | string | number;
      readonly cy: bigint | string | number;
    },
    options?: PptxEditOptions,
  ): PptxMutationResult {
    return this.mutate(
      {
        command: "edit_shape_bounds",
        slideId: toWireUint64(slideId),
        shapeId,
        x: toSignedInt64Wire(bounds.x),
        y: toSignedInt64Wire(bounds.y),
        cx: toSignedInt64Wire(bounds.cx),
        cy: toSignedInt64Wire(bounds.cy),
      },
      options,
    );
  }

  editPictureStyle(
    slideId: bigint | string | number,
    shapeId: number,
    style: PptxPictureStylePatch,
    options?: PptxEditOptions,
  ): PptxMutationResult {
    const req: Record<string, unknown> = {
      command: "edit_picture_style",
      slideId: toWireUint64(slideId),
      shapeId,
    };
    if (style.cropL !== undefined) req["cropL"] = style.cropL;
    if (style.cropT !== undefined) req["cropT"] = style.cropT;
    if (style.cropR !== undefined) req["cropR"] = style.cropR;
    if (style.cropB !== undefined) req["cropB"] = style.cropB;
    if (style.opacityPct !== undefined) req["opacityPct"] = style.opacityPct;
    return this.mutate(req, options);
  }

  editTableCellText(
    slideId: bigint | string | number,
    shapeId: number,
    rowIndex: number,
    colIndex: number,
    paragraphs: readonly string[],
    options?: PptxEditOptions,
  ): PptxMutationResult {
    return this.mutate(
      {
        command: "edit_table_cell_text",
        slideId: toWireUint64(slideId),
        shapeId,
        rowIndex,
        colIndex,
        paragraphs,
      },
      options,
    );
  }

  undo(): PptxHistoryResult {
    const obj = expectRecord(
      unwrapEnvelope(
        this.binding.call(
          JSON.stringify({ command: "undo" }),
          this.emptyInputs(),
        ),
      ),
      "pptx.undo",
    );
    const result: PptxHistoryResult = {
      changed: expectBoolean(obj, "changed"),
      versionId: expectString(obj, "versionId"),
      isDirty: expectBoolean(obj, "isDirty"),
      canUndo: expectBoolean(obj, "canUndo"),
      canRedo: expectBoolean(obj, "canRedo"),
    };
    this.version = result.versionId;
    this.dirty = result.isDirty;
    return result;
  }

  redo(): PptxHistoryResult {
    const obj = expectRecord(
      unwrapEnvelope(
        this.binding.call(
          JSON.stringify({ command: "redo" }),
          this.emptyInputs(),
        ),
      ),
      "pptx.redo",
    );
    const result: PptxHistoryResult = {
      changed: expectBoolean(obj, "changed"),
      versionId: expectString(obj, "versionId"),
      isDirty: expectBoolean(obj, "isDirty"),
      canUndo: expectBoolean(obj, "canUndo"),
      canRedo: expectBoolean(obj, "canRedo"),
    };
    this.version = result.versionId;
    this.dirty = result.isDirty;
    return result;
  }

  save(options?: PptxSaveOptions): PptxSaveResult {
    const scope = this.binding.createCancelScope(options?.signal);
    try {
      const req = buildSaveCommand({
        cancelId: scope.cancelId,
        expectedSourceVersion: options?.expectedSourceVersion,
        target: options?.target,
        targetId: options?.targetId,
        trackReceipt: options?.trackReceipt,
      });
      const meta = parseSaveWireMeta(
        unwrapEnvelope(
          this.binding.call(JSON.stringify(req), this.emptyInputs()),
        ),
        "pptx.save",
      );
      const bytes = this.binding.takeOutput(meta.outputSlot, options?.signal);
      this.dirty = meta.isDirty;
      this.confirmedVersion = meta.savedVersion;
      return {
        bytes,
        sourceVersion: meta.sourceVersion,
        versionId: meta.versionId,
        requestVersion: meta.requestVersion,
        requestSeq: meta.requestSeq,
        receiptId: meta.receiptId,
        target: meta.target,
        targetId: meta.targetId,
        contentHash: meta.contentHash,
        isDirty: meta.isDirty,
        savedVersion: meta.savedVersion,
      };
    } finally {
      scope.dispose();
    }
  }

  beginSave(options?: PptxSaveOptions): PptxSaveResult {
    return this.save({
      ...options,
      target: options?.target ?? "primary",
      trackReceipt: options?.trackReceipt ?? true,
    });
  }

  confirmSave(receipt: SaveReceiptInput): ConfirmSaveResult {
    const result = parseConfirmSaveResult(
      unwrapEnvelope(
        this.binding.call(
          JSON.stringify(buildConfirmSaveCommand(receipt)),
          this.emptyInputs(),
        ),
      ),
      "pptx.confirm_save",
    );
    this.dirty = result.isDirty;
    this.confirmedVersion = result.savedVersion;
    return result;
  }

  cancelSave(receiptId: bigint | string | number): CancelSaveResult {
    const result = parseCancelSaveResult(
      unwrapEnvelope(
        this.binding.call(
          JSON.stringify({
            command: "cancel_save",
            receiptId: toWireUint64(receiptId),
          }),
          this.emptyInputs(),
        ),
      ),
      "pptx.cancel_save",
    );
    this.dirty = result.isDirty;
    this.confirmedVersion = result.savedVersion;
    return result;
  }

  saveStatus(): SaveStatusResult {
    const result = parseSaveStatusResult(
      unwrapEnvelope(
        this.binding.call(
          JSON.stringify({ command: "save_status" }),
          this.emptyInputs(),
        ),
      ),
      "pptx.save_status",
    );
    this.dirty = result.isDirty;
    this.confirmedVersion = result.savedVersion;
    this.version = result.versionId;
    return result;
  }

  close(): void {
    if (this.closed) {
      return;
    }
    this.closed = true;
    this.binding.close();
  }
}

export async function openPptx(
  bytes: Uint8Array,
  options: OpenPptxOptions,
): Promise<PptxSession> {
  return PptxSession.open(bytes, options);
}
