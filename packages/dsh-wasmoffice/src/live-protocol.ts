/**
 * Browser-safe live session protocol shared between the DSH host services
 * and the standardized DSH right-sidebar tab client bundle.
 */

export type LiveDocumentFormat = "pptx" | "docx" | "xlsx" | "pdf";
export type LiveSessionStatus = "idle" | "editing" | "ready" | "error";

export const WASMOFFICE_API_PREFIX = "/wasmoffice-api";
export const WASMOFFICE_TAB_ID = "wasmoffice-document";
export const WASMOFFICE_TAB_KIND = "wasmoffice";
export const WASMOFFICE_SUPPORTED_EXTENSIONS: readonly string[] = Object.freeze(
  ["pptx", "docx", "xlsx", "pdf"],
);

export type LiveTargetLocation =
  | {
      readonly format: "pptx";
      readonly slideIndex?: number | undefined;
      readonly objectId?: string | undefined;
    }
  | {
      readonly format: "docx";
      readonly blockIndex?: number | undefined;
      readonly startUtf16?: number | undefined;
      readonly endUtf16?: number | undefined;
      readonly query?: string | undefined;
    }
  | {
      readonly format: "xlsx";
      readonly sheetName?: string | undefined;
      readonly sheetIndex?: number | undefined;
      readonly cellRef?: string | undefined;
    }
  | {
      readonly format: "pdf";
      readonly page?: number | undefined;
      readonly query?: string | undefined;
    };

export interface LiveDocumentEntry {
  readonly key: string;
  readonly kind: "file" | "deck";
  readonly format: LiveDocumentFormat;
  readonly name: string;
  readonly relativePath?: string | undefined;
  readonly deckId?: string | undefined;
  readonly revision: number;
  readonly updatedAt: string;
  readonly slideCount?: number | undefined;
  readonly totalPlannedPages?: number | undefined;
  readonly activePageIndex?: number | undefined;
  readonly targetLocation?: LiveTargetLocation | undefined;
  readonly lastChangeSummary?: string | undefined;
}

export interface LiveActivityState {
  readonly callId: string;
  readonly toolName: string;
  readonly label: string;
  readonly targetLabel?: string | undefined;
  readonly stepIndex?: number | undefined;
  readonly stepTotal?: number | undefined;
  readonly startedAt: string;
  readonly updatedAt: string;
}

export interface LiveTimelineEntry {
  readonly id: string;
  readonly toolName: string;
  readonly label: string;
  readonly status: "running" | "done" | "error";
  readonly summary?: string | undefined;
  readonly documentKey?: string | undefined;
  readonly activePageIndex?: number | undefined;
  readonly startedAt: string;
  readonly finishedAt?: string | undefined;
}

export interface LiveSessionSnapshot {
  readonly sessionId: string;
  readonly openRev: number;
  readonly revision: number;
  readonly status: LiveSessionStatus;
  readonly activeDocumentKey?: string | undefined;
  readonly activity?: LiveActivityState | undefined;
  readonly documents: readonly LiveDocumentEntry[];
  readonly timeline: readonly LiveTimelineEntry[];
  readonly error?: string | undefined;
}

export type LiveSseEvent =
  | { readonly type: "snapshot"; readonly snapshot: LiveSessionSnapshot }
  | { readonly type: "state"; readonly snapshot: LiveSessionSnapshot }
  | {
      readonly type: "document_updated";
      readonly snapshot: LiveSessionSnapshot;
      readonly documentKey: string;
      readonly revision: number;
    }
  | { readonly type: "heartbeat"; readonly timestamp: string };

/** Infer a supported live-preview format from a workspace path or filename. */
export function inferLiveFormat(
  filePath: string,
): LiveDocumentFormat | undefined {
  const clean = filePath.split(/[?#]/, 1)[0] ?? "";
  const dot = clean.lastIndexOf(".");
  if (dot < 0) return undefined;
  const ext = clean.slice(dot + 1).toLowerCase();
  if (ext === "pptx" || ext === "docx" || ext === "xlsx" || ext === "pdf") {
    return ext;
  }
  return undefined;
}
