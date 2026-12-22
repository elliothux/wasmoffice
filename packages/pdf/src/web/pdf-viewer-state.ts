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

export function buildPdfSnapshotUpdate(params: {
  old: PdfEditorData;
  state: PdfQuery;
  readingMode: "single" | "continuous" | "double";
  matches: readonly PdfMatch[];
  searchQuery: string;
  matchIndex: number;
  searching: boolean;
  searchPage: number;
  input: ReturnType<NonNullable<PdfViewHooks["inputState"]>>;
  zoom: number;
  autoZoom: boolean;
  hasRangeSelection: boolean;
  selection: { anchor: number; focus: number };
  dragging: boolean;
  blocking: number;
  paused: boolean;
  recoveryNeeded: boolean;
  closed: boolean;
  errorMessage: string;
  diagnostics: readonly string[];
}) {
  const { old, state, input } = params;
  const marqueeMode = input.marqueeMode ?? null;
  const data: PdfEditorData =
    old.query === state &&
    old.readingMode === params.readingMode &&
    old.matches === params.matches &&
    old.searchQuery === params.searchQuery &&
    old.matchIndex === params.matchIndex &&
    old.searching === params.searching &&
    old.searchPage === params.searchPage &&
    old.property === input.property &&
    old.propertyReason === input.propertyReason &&
    old.applying === input.applying &&
    old.propertyDraft === input.propertyDraft &&
    old.marqueeMode === marqueeMode
      ? old
      : {
          readingMode: params.readingMode,
          query: state,
          matches: params.matches,
          searchQuery: params.searchQuery,
          matchIndex: params.matchIndex,
          searching: params.searching,
          searchPage: params.searchPage,
          property: input.property,
          propertyReason: input.propertyReason,
          applying: input.applying,
          propertyDraft: input.propertyDraft,
          marqueeMode,
        };
  return {
    revision: state.revision,
    contentRevision: state.contentRevision,
    canUndo: state.canUndo && !input.draft && !input.applying,
    canRedo: state.canRedo && !input.draft && !input.applying,
    page: state.pages.findIndex((page) => page.id === state.page),
    pageCount: state.pages.length,
    zoom: params.zoom,
    autoZoom: params.autoZoom,
    selection: params.hasRangeSelection
      ? "pages"
      : params.selection.anchor === params.selection.focus
        ? ""
        : `${params.selection.anchor}:${params.selection.focus}`,
    composition: input.composition,
    dragging: params.dragging || input.dragging === true,
    draft: input.draft,
    busy: Math.max(params.blocking, input.applying ? 1 : 0),
    paused: params.paused,
    recoveryNeeded: params.recoveryNeeded,
    closed: params.closed,
    error: params.errorMessage,
    readOnlyReason: state.readOnlyReason,
    diagnostics: params.diagnostics,
    data,
  };
}
