import type {
  XlsxCell,
  XlsxCellFormat,
  XlsxQuery,
  XlsxViewport,
  XlsxSelectionGeometry,
} from "../core/xlsx.js";
import { preventImeLineBreak } from "@wasmoffice/web-core/text-input";
import { DocumentError } from "@wasmoffice/wasm/abi/session";
import { spreadsheetDate } from "../core/xlsx-filter.js";
import type { XlsxClient } from "./xlsx.js";
import type { CellReplace } from "../core/xlsx-frame.js";
import type { CellFormulaSession } from "@wasmoffice/web-core/cell-formula-session";
import type { SpreadsheetEditorQueue } from "./spreadsheet-editor-queue.js";
import { focusedElement } from "@wasmoffice/web-core/editor-state";
import { bindSpreadsheetClipboard } from "./spreadsheet-clipboard.js";

export function queueCellDraft(
  queue: SpreadsheetEditorQueue,
  session: CellFormulaSession<CellDraft>,
  begin: (replace: boolean, retainValue?: boolean) => void,
  handle: (action: () => Promise<unknown>) => void,
): void {
  if (queue.pending === 0) begin(true);
  else {
    const intent = session.defer();
    handle(() =>
      queue.run(async () => {
        if (session.resume(intent)) begin(true, true);
      }),
    );
  }
}

export function moveGridSelection(
  client: XlsxClient,
  queue: SpreadsheetEditorQueue,
  input: HTMLTextAreaElement,
  movement: { direction: GridDirection; extend: boolean },
  host: {
    revision(): number;
    commit(): Promise<boolean>;
    select(state: XlsxQuery): void;
    present(): Promise<void>;
    focus(): void;
  },
): Promise<void> {
  const origin = focusedElement(input);
  return queue.run(async () => {
    if (!(await host.commit())) {
      try {
        host.select(
          await client.execute({
            operation: "navigateXlsx",
            revision: host.revision(),
            ...movement,
          }),
        );
      } finally {
        await host.present();
      }
    }
    if (input.isConnected && focusedElement(input) === origin) host.focus();
  });
}

export type RichDraftSelection = {
  draft: CellDraft;
  input: string;
  text: string;
  start: number;
  end: number;
  patch?: XlsxCellFormat;
};

export function richDraftSelection(
  session: CellFormulaSession<CellDraft>,
  element: HTMLTextAreaElement,
  patch?: XlsxCellFormat,
): RichDraftSelection | undefined {
  const { draft, input } = session;
  if (!draft || session.composing || (!draft.rich && input.startsWith("=")))
    return undefined;
  const fontFields = [
    "family",
    "size",
    "bold",
    "italic",
    "underline",
    "strike",
    "script",
    "color",
  ];
  if (patch && !Object.keys(patch).every((field) => fontFields.includes(field)))
    return undefined;
  const prefix = !draft.rich && input.startsWith("'") ? 1 : 0;
  const start = Math.max(0, element.selectionStart - prefix);
  const end = element.selectionEnd - prefix;
  if (start >= end) return undefined;
  return {
    draft,
    input,
    text: input.slice(prefix),
    start,
    end,
    ...(patch ? { patch } : {}),
  };
}

export function requireRichDraft(
  session: CellFormulaSession<CellDraft>,
  selection: RichDraftSelection,
): void {
  if (session.draft !== selection.draft || session.input !== selection.input)
    throw new Error("Cell draft changed");
}

export interface CellDraft {
  sheet: string;
  address: string;
  revision: number;
  originalInput?: string | undefined;
  rich?: boolean;
}

export async function commitCellDraft(
  client: XlsxClient,
  draft: CellDraft,
  text: string,
  acceptWarnings: boolean,
) {
  if (text === draft.originalInput) {
    // A separate client command may have changed the workbook while the field was open.
    const current = await client.execute({
      operation: "queryXlsx",
      range: draft.address,
    });
    if (current.revision !== draft.revision)
      throw new DocumentError(
        "revision-conflict",
        "Workbook revision changed",
        "",
        -1,
      );
    return;
  }
  return client.execute(replaceCellDraft(draft, text, acceptWarnings));
}

export function replaceCellDraft(
  draft: CellDraft,
  text: string,
  acceptWarnings: boolean,
): CellReplace {
  return {
    operation: "replaceXlsx",
    date: spreadsheetDate(),
    revision: draft.revision,
    sheet: draft.sheet,
    range: draft.address,
    values: [[text]],
    literal: false,
    acceptWarnings,
    ...(draft.rich ? { rich: { start: 0, end: 0 } } : {}),
  };
}

export function requireCellCompositionEnd(composing: boolean): void {
  if (composing)
    throw new Error(
      "Cell editing is unfinished: complete or cancel composition first",
    );
}

export function beginCellDraft(
  session: CellFormulaSession<CellDraft>,
  input: HTMLTextAreaElement,
  style: () => void,
  { sheet, revision }: XlsxQuery,
  cell: XlsxCell | undefined,
  replace: boolean,
  retainValue: boolean,
): void {
  if (!cell) throw new Error("Select a visible cell first");
  if (cell.readOnlyReason && !cell.richText)
    throw new Error(cell.readOnlyReason);
  const original =
    cell.richText && cell.value.kind === "text" ? cell.value.value : cell.input;
  const text = retainValue ? undefined : replace ? "" : original;
  session.begin(
    {
      sheet,
      revision,
      address: cell.address,
      originalInput: replace ? undefined : original,
      ...(cell.richText ? { rich: true } : {}),
    },
    text ?? input.value,
  );
  if (text !== undefined) input.value = text;
  style();
  if (text !== undefined) {
    input.focus({ preventScroll: true });
    input.setSelectionRange(input.value.length, input.value.length);
  }
}

export function bindCellDraft(
  input: HTMLTextAreaElement,
  signal: AbortSignal,
  session: CellFormulaSession<CellDraft>,
  host: {
    start(): boolean;
    changed(): void;
    discard(): void;
    canBlur(): boolean;
    blur(): void;
    reject(error: unknown): void;
  },
): void {
  const options = { signal };
  // Defined while composing. Only a draft opened by this candidate can be discarded.
  let startedDraft: boolean | undefined;
  input.addEventListener(
    "beforeinput",
    (event) => {
      if (preventImeLineBreak(event, startedDraft !== undefined)) return;
      if (!event.inputType.startsWith("insert")) return;
      try {
        host.start();
      } catch (error) {
        event.preventDefault();
        host.reject(error);
      }
    },
    options,
  );
  input.addEventListener(
    "compositionstart",
    () => {
      try {
        startedDraft = host.start();
        session.composing = true;
        host.changed();
      } catch (error) {
        host.reject(error);
      }
    },
    options,
  );
  input.addEventListener(
    "compositionend",
    (event) => {
      session.composing = false;
      session.change(input.value);
      if (startedDraft && event.data === "") host.discard();
      else host.changed();
      startedDraft = undefined;
    },
    options,
  );
  input.addEventListener(
    "input",
    () => {
      session.change(input.value);
      host.changed();
    },
    options,
  );
  input.addEventListener(
    "blur",
    () => {
      if (session.active && !session.composing && host.canBlur()) host.blur();
    },
    options,
  );
}

export function bindGridCellInput(
  input: HTMLTextAreaElement,
  signal: AbortSignal,
  session: CellFormulaSession<CellDraft>,
  clipboard: Parameters<typeof bindSpreadsheetClipboard>[2],
  host: Parameters<typeof bindCellDraft>[3] & {
    handle: Parameters<typeof bindSpreadsheetClipboard>[5];
  },
): void {
  bindCellDraft(input, signal, session, host);
  bindSpreadsheetClipboard(
    input,
    signal,
    clipboard,
    () => session.composing,
    () => session.active,
    host.handle,
    host.reject,
  );
}

export function prepareGridInput(input: HTMLTextAreaElement): void {
  Object.assign(input.style, {
    position: "fixed",
    padding: "0",
    border: "0",
    resize: "none",
    font: "14px sans-serif",
    zIndex: "2",
    boxSizing: "border-box",
  });
  input.tabIndex = -1;
  input.autocomplete = "off";
  input.spellcheck = false;
  input.setAttribute("autocapitalize", "off");
  input.setAttribute("aria-label", "Cell input");
}

export function paintGridSelection(
  context: CanvasRenderingContext2D,
  rect: XlsxSelectionGeometry,
  layout: XlsxViewport,
): void {
  context.save();
  context.beginPath();
  context.rect(
    layout.rtl ? 0 : layout.headerWidth,
    layout.headerHeight,
    layout.regions[0]!.width - layout.headerWidth,
    layout.regions[0]!.height - layout.headerHeight,
  );
  context.clip();
  context.fillStyle = "rgba(37, 99, 235, 0.10)";
  context.strokeStyle = "#2563eb";
  context.lineWidth = 1.5;
  for (const piece of rect.rects) {
    context.fillRect(piece.x, piece.y, piece.width, piece.height);
    context.strokeRect(piece.x, piece.y, piece.width, piece.height);
  }
  for (const piece of rect.spillRects) {
    context.strokeRect(piece.x, piece.y, piece.width, piece.height);
  }
  context.restore();
}

export function syncCellDraftUi(
  input: HTMLTextAreaElement,
  formula: {
    prepare(): void;
    update(
      active: boolean,
      cell: XlsxCell | undefined,
      readOnly: boolean,
    ): void;
  },
  draft: CellDraft | undefined,
  hasIntent: boolean,
  scale: number,
  layout: XlsxViewport | undefined,
  viewportWidth: number,
  cell: XlsxCell | undefined,
  readOnly: boolean,
  selection?: XlsxSelectionGeometry,
): void {
  formula.prepare();
  styleCellDraft(
    input,
    draft,
    scale,
    layout,
    viewportWidth,
    selection,
    cell?.address,
  );
  formula.update(!!draft || hasIntent, cell, readOnly);
}

export function styleCellDraft(
  input: HTMLTextAreaElement,
  draft: { address: string } | undefined,
  scale: number,
  layout: XlsxViewport | undefined,
  viewportWidth: number,
  selection: XlsxSelectionGeometry | undefined,
  address: string | undefined,
): void {
  const cell = layout?.cells.find(
    (item) => item.cell.address === (draft?.address ?? address),
  );
  const rect = cell?.rect;
  if (selection) {
    input.style.left = `${Math.max(cell?.clip.x ?? (layout?.rtl ? 0 : layout?.headerWidth) ?? 0, rect?.x ?? selection.x) * scale}px`;
    input.style.top = `${Math.max(cell?.clip.y ?? layout?.headerHeight ?? 0, rect?.y ?? selection.y) * scale}px`;
  }
  input.toggleAttribute("data-wasmoffice-canvas-input", !draft);
  input.style.opacity = draft ? "1" : "0";
  input.style.pointerEvents = draft ? "auto" : "none";
  input.style.border = draft ? "2px solid #2563eb" : "0";
  input.style.width = draft
    ? `${Math.max(1, Math.min(Math.max(120, (rect?.width ?? 90) * scale), (cell ? (cell.clip.x + cell.clip.width) * scale : viewportWidth) - parseFloat(input.style.left)))}px`
    : "1px";
  input.style.height = draft
    ? `${Math.max(1, Math.min(Math.max(24, (rect?.height ?? 18) * scale), cell ? (cell.clip.y + cell.clip.height) * scale - parseFloat(input.style.top) : Infinity))}px`
    : "1px";
}

export type GridDirection = "left" | "right" | "up" | "down" | "home";

interface SpreadsheetKeyHost {
  rtl: boolean;
  paused: boolean;
  readOnly: boolean;
  composing: boolean;
  draft: boolean;
  cancelDraft(): void;
  handle(action: () => Promise<unknown>): void;
  move(direction: GridDirection, extend?: boolean): Promise<void>;
  undo(): Promise<void>;
  redo(): Promise<void>;
  edit(): Promise<void>;
  clear(): Promise<void>;
  formatSelection?(format: "bold" | "italic" | "underline"): boolean;
}

/** Native cell drafts keep their text shortcuts; grid keys use the editor's queue. */
export function spreadsheetKey(
  event: KeyboardEvent,
  host: SpreadsheetKeyHost,
): void {
  if (
    event.defaultPrevented ||
    host.paused ||
    event.isComposing ||
    host.composing
  )
    return;
  if (event.key === "Escape") {
    event.preventDefault();
    host.cancelDraft();
    return;
  }
  const fromButton =
    event.target instanceof Element && event.target.closest("button") !== null;
  if (host.draft) {
    const key = event.key.toLowerCase();
    const format =
      key === "b"
        ? "bold"
        : key === "i"
          ? "italic"
          : key === "u"
            ? "underline"
            : undefined;
    if (
      (event.ctrlKey || event.metaKey) &&
      !event.altKey &&
      !event.shiftKey &&
      !host.readOnly &&
      format &&
      host.formatSelection?.(format)
    ) {
      event.preventDefault();
      return;
    }
    if (
      event.key === "Enter" &&
      event.altKey &&
      !event.metaKey &&
      !event.shiftKey &&
      event.target instanceof HTMLTextAreaElement
    ) {
      event.preventDefault();
      // Keep the line break in the textarea's native undo history.
      if (!host.readOnly && !event.target.readOnly)
        event.target.ownerDocument.execCommand("insertText", false, "\n");
      return;
    }
    if (event.key === "Enter" && (event.ctrlKey || event.metaKey)) return;
    if (
      !fromButton &&
      ((event.key === "Enter" && !event.shiftKey) || event.key === "Tab")
    ) {
      event.preventDefault();
      host.handle(() =>
        host.move(
          event.key === "Tab" ? (event.shiftKey ? "left" : "right") : "down",
        ),
      );
    }
    return;
  }
  if (
    (event.ctrlKey || event.metaKey) &&
    !event.altKey &&
    ["z", "y"].includes(event.key.toLowerCase())
  ) {
    event.preventDefault();
    if (host.readOnly) return;
    host.handle(() =>
      event.shiftKey || event.key.toLowerCase() === "y"
        ? host.redo()
        : host.undo(),
    );
    return;
  }
  if (fromButton) return;
  const directions: Record<string, GridDirection | undefined> = {
    ArrowLeft: host.rtl ? "right" : "left",
    ArrowRight: host.rtl ? "left" : "right",
    ArrowUp: "up",
    ArrowDown: "down",
    Home: "home",
    Enter: event.shiftKey ? "up" : "down",
    Tab: event.shiftKey ? "left" : "right",
  };
  const direction = directions[event.key];
  if (direction) {
    event.preventDefault();
    host.handle(() =>
      host.move(
        direction,
        event.shiftKey && event.key !== "Tab" && event.key !== "Enter",
      ),
    );
  } else if (event.key === "F2") {
    event.preventDefault();
    if (!host.readOnly) host.handle(() => host.edit());
  } else if (event.key === "Delete" || event.key === "Backspace") {
    event.preventDefault();
    if (!host.readOnly && !event.repeat) host.handle(() => host.clear());
  }
}

export function bindSpreadsheetKeys(
  targets: readonly HTMLElement[],
  signal: AbortSignal,
  host: () => Parameters<typeof spreadsheetKey>[1],
): void {
  const keydown = (event: KeyboardEvent) => spreadsheetKey(event, host());
  for (const target of targets)
    target.addEventListener("keydown", keydown, { signal });
}
