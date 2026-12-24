import {
  DocumentError,
  type EditState,
  type DocxSelection,
  type DocxSelectionGeometry,
} from "../core/foundation.js";
import type { PageLayout } from "../core/preview.js";
import {
  EditorState,
  type EditorSnapshot,
} from "@wasmoffice/web-core/editor-state";
import type { FoundationClient } from "./foundation.js";
import { PageCanvas } from "./page-canvas.js";
import type { DocxSelectionView } from "../core/docx-hit.js";
import { docxSelectionRequest } from "../core/docx-frame.js";
import { createDocumentReview } from "./document-review.js";
import { createDocumentSources } from "./document-sources.js";
import { createDocumentPages } from "./document-page.js";
import { createDocumentObjects } from "./document-objects.js";
import { createDocumentClipboard } from "./document-clipboard.js";
import { createDocumentTables } from "./document-tables.js";
import { createDocumentSearch } from "./document-search.js";
import { createDocumentFormatting } from "./document-formatting.js";

/** Domain operations share the editor's live state and transaction barriers. */
export interface DocumentHost {
  read<T>(operation: () => Promise<T>): Promise<T>;
  edit(
    operation: () => Promise<EditState | undefined>,
    focus?: boolean,
  ): Promise<void>;
  snapshot(): EditorSnapshot;
  layout(): PageLayout;
  selection(): DocxSelection;
}

export interface DocumentSubsystemHost extends DocumentHost {
  state(): EditState;
  endGroup(): void;
  write<T>(operation: () => Promise<T>): Promise<T>;
  changed(state: EditState): Promise<void>;
  shownRevision(): string | undefined;
  showRevisionGeometry(
    id: string,
    geometry: DocxSelectionGeometry,
  ): Promise<void>;
  paste(text: string): Promise<void>;
  subscribe?: ((listener: () => void) => () => void) | undefined;
  setZoom?: ((zoom: number) => Promise<void>) | undefined;
  restoreFocus?: (() => void) | undefined;
}

export function createDocumentSubsystems(
  client: FoundationClient,
  profile: Record<string, string>,
  host: DocumentSubsystemHost,
) {
  return {
    formatting: createDocumentFormatting(client, profile, host),
    review: createDocumentReview(client, host),
    sources: createDocumentSources(client, profile, host),
    pages: createDocumentPages(client, profile, host),
    objects: createDocumentObjects(client, profile, host),
    clipboard: createDocumentClipboard(client, profile, host),
    tables: createDocumentTables(client, profile, host),
    search: createDocumentSearch(client, host),
  };
}

export async function openDocumentSurface(
  client: FoundationClient,
  profile: Record<string, string>,
  signal?: AbortSignal,
) {
  const surface = await PageCanvas.create(client, signal);
  try {
    const layout = await surface.layout(profile);
    const state = await client.execute({ operation: "editState" });
    if (state.selection)
      await client.execute({
        operation: "selectDocx",
        revision: state.revision,
        selection: state.selection,
      });
    signal?.throwIfAborted();
    return { surface, layout, state };
  } catch (error) {
    surface.dispose();
    throw error;
  }
}

export async function loadDocxSelectionView(
  client: FoundationClient,
  state: EditState,
  layout: PageLayout,
  existing: DocxSelectionView | undefined,
  assertOpen: () => void,
  currentLayout: () => PageLayout,
): Promise<DocxSelectionView | undefined> {
  const layoutId = layout.id;
  const request = docxSelectionRequest(state);
  const view =
    !existing && request
      ? await client.execute({
          operation: "docxSelectionView",
          layoutId,
          ...request,
        })
      : existing;
  assertOpen();
  const latest = currentLayout();
  if (
    latest.id !== layoutId ||
    (view && (view.layoutId !== layoutId || view.revision !== latest.revision))
  )
    throw new Error("Selection geometry belongs to a stale layout");
  return view;
}

export function createDocumentState(
  state: EditState,
  layout: PageLayout,
  selection: string,
): EditorState<EditState> {
  return new EditorState("docx", {
    revision: state.revision,
    contentRevision: state.contentRevision,
    canUndo: state.canUndo,
    canRedo: state.canRedo,
    readOnlyReason: state.readOnlyReason ?? "",
    pageCount: layout.regions.length,
    selection,
    diagnostics: layout.diagnostics,
    data: state,
  });
}

export function publishDocumentState(
  observable: EditorState<EditState>,
  input: {
    state: EditState;
    layout: PageLayout;
    page: number;
    cssScale: number;
    autoZoom: boolean;
    selection: string;
    composition: boolean;
    dragging: boolean;
    busy: number;
    blocking: number;
    paused: boolean;
    recoveryNeeded: boolean;
    closed: boolean;
    error: string;
  },
): void {
  observable.update({
    revision: input.state.revision,
    contentRevision: input.state.contentRevision,
    canUndo: input.state.canUndo,
    canRedo: input.state.canRedo,
    page: input.page,
    pageCount: input.layout.regions.length,
    zoom: input.cssScale * 0.75,
    autoZoom: input.autoZoom,
    selection: input.selection,
    composition: input.composition,
    dragging: input.dragging,
    busy: input.busy,
    blocking: input.blocking,
    paused: input.paused,
    recoveryNeeded: input.recoveryNeeded,
    closed: input.closed,
    error: input.error,
    diagnostics: input.layout.diagnostics,
    data: input.state,
  });
}

export function assertDocumentEnqueueable(input: {
  closed: boolean;
  paused: boolean;
  blocked: Error | undefined;
  resuming: boolean;
  composing: boolean;
  composition: boolean | "non-blocking" | "resize";
  output: boolean;
  navigation: boolean;
}): void {
  if (input.closed) throw new Error("Editor is disposed");
  if (input.paused && !input.output) throw new Error("Editor input is paused");
  if (input.blocked && !input.output && !input.navigation) throw input.blocked;
  if (input.resuming) throw new Error("Wait for editing to resume");
  if (
    input.composition !== true &&
    input.composition !== "resize" &&
    input.composing
  ) {
    throw new DocumentError(
      "busy",
      "Complete or cancel composition before this operation",
      "",
      -1,
    );
  }
}
