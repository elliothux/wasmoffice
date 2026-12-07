import type { FrameRequest } from "@open-document/web-core/frame";
import type { SurfaceBitmap } from "@open-document/web-core/image";
import type { DocxCommand, DocxResult } from "./docx-command.js";
import type { DocxSelectionViewRequest } from "./docx-hit.js";
import type { EditState } from "./foundation.js";
import type { PageLayout } from "./preview.js";

export type DocxEditCommand = {
  [Operation in DocxCommand["operation"]]: DocxResult<
    Extract<DocxCommand, { operation: Operation }>
  > extends EditState
    ? Extract<DocxCommand, { operation: Operation }>
    : never;
}[DocxCommand["operation"]];

export interface DocxViewRequest {
  profile: Record<string, string>;
  knownImages: string[];
  imageScale?: number;
  viewPage?: number | undefined;
}

export type DocxFrameRequest = FrameRequest<DocxEditCommand, DocxViewRequest>;

export type DocxPresentationRequest = DocxViewRequest & {
  operation: "presentDocx";
  selectionView?: DocxSelectionViewRequest | undefined;
  reuseLayoutId?: number | undefined;
};

export interface DocxPresentation {
  layout: PageLayout;
  bitmaps: SurfaceBitmap[];
  imageScale: number;
}

export function docxSelectionRequest(
  state: EditState,
): DocxSelectionViewRequest | undefined {
  const selection = state.selection;
  if (!selection) return undefined;
  const formatTable = !!state.formatting?.table;
  return {
    revision: state.revision,
    selection,
    formatTable,
    describeText:
      state.compositionId === null &&
      state.drawingGestureId === null &&
      (formatTable || !state.formatting?.cellSelection.value),
  };
}
