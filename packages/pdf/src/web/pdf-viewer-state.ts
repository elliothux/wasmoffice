import { EditorState } from "@wasmoffice/web-core/editor-state";
import type { PdfLayout, PdfQuery } from "../core/pdf.js";
import type { PdfMarqueeMode } from "./pdf-marquee.js";
import type { PdfDraftState } from "./pdf-draft-session.js";

export function layoutState(state: PdfQuery, layout: PdfLayout): PdfQuery {
  return {
    ...state,
    page: layout.page,
    readOnlyReason: layout.readOnlyReason || state.readOnlyReason,
  };
}

export interface PdfMatch {
  page: string;
  start: number;
  end: number;
}

export interface PdfEditorData {
  readonly readingMode: "single" | "continuous" | "double";
  readonly query: PdfQuery;
  readonly matches: readonly PdfMatch[];
  readonly matchIndex: number;
  readonly searching: boolean;
  readonly searchQuery: string;
  readonly searchPage: number;
  readonly property: string;
  readonly propertyReason: string;
  readonly applying: boolean;
  readonly propertyDraft: PdfDraftState | undefined;
  readonly marqueeMode: PdfMarqueeMode | null;
}

export interface PdfViewHooks {
  inputState?(): {
    draft: boolean;
    composition: boolean;
    dragging?: boolean;
    property: string;
    propertyReason: string;
    applying: boolean;
    propertyDraft: PdfDraftState | undefined;
    marqueeMode?: PdfMarqueeMode | null;
  };
  marqueeActive?(): boolean;
  pauseChanged?(): void;
  checkDraft?(): void;
  checkClose?(): void;
  stateChanged?(): void;
  annotationClick?(id: string | null): Promise<void>;
}

export const idlePdfInput: ReturnType<NonNullable<PdfViewHooks["inputState"]>> =
  {
    draft: false,
    composition: false,
    property: "",
    propertyReason: "",
    applying: false,
    propertyDraft: undefined,
    marqueeMode: null,
  };

export function createPdfEditorState(
  state: PdfQuery,
): EditorState<PdfEditorData> {
  return new EditorState<PdfEditorData>("pdf", {
    revision: state.revision,
    contentRevision: state.contentRevision,
    canUndo: state.canUndo,
    canRedo: state.canRedo,
    page: state.pages.findIndex((page) => page.id === state.page),
    pageCount: state.pages.length,
    selection: "",
    readOnlyReason: state.readOnlyReason,
    diagnostics: state.diagnostics,
    data: {
      readingMode: "single",
      query: state,
      matches: [],
      matchIndex: -1,
      searching: false,
      searchQuery: "",
      searchPage: 0,
      property: "",
      propertyReason: "",
      applying: false,
      propertyDraft: undefined,
      marqueeMode: null,
    },
  });
}
