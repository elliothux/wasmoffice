import type {
  XlsxCell,
  XlsxViewport,
  XlsxSelectionGeometry,
} from "../core/xlsx.js";
import { preventImeLineBreak } from "@open-document/web-core/text-input";
import { DocumentError } from "@open-document/wasm/abi/session";
import { spreadsheetDate } from "../core/xlsx-filter.js";
import type { XlsxClient } from "./xlsx.js";

export interface CellDraft {
  sheet: string;
  address: string;
  revision: number;
  originalInput?: string;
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
  return client.execute({
    operation: "replaceXlsx",
    date: spreadsheetDate(),
    revision: draft.revision,
    sheet: draft.sheet,
    range: draft.address,
    values: [[text]],
    literal: false,
    acceptWarnings,
  });
}

export function requireCellCompositionEnd(composing: boolean): void {
  if (composing)
    throw new Error(
      "Cell editing is unfinished: complete or cancel composition first",
    );
}

export function showCellDraft(
  input: HTMLTextAreaElement,
  style: () => void,
  text: string | undefined,
): void {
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
  host: {
    start(): boolean;
    composition(active: boolean, discardDraft?: boolean): void;
    changed(): void;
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
        host.composition(true);
      } catch (error) {
        host.reject(error);
      }
    },
    options,
  );
  input.addEventListener(
    "compositionend",
    (event) => {
      host.composition(false, startedDraft && event.data === "");
      startedDraft = undefined;
    },
    options,
  );
  input.addEventListener("input", () => host.changed(), options);
  input.addEventListener("blur", () => host.blur(), options);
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
  input.toggleAttribute("data-od-canvas-input", !draft);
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
        event.target.ownerDocument.execCommand("insertLineBreak");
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
