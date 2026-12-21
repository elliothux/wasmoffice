import type { DrawingBatch } from "@wasmoffice/wasm/abi/drawing";
import type { PptxObjectEdit } from "./pptx-object-edit.js";
import type { PptxGeometry } from "./pptx-objects.js";

export type PptxPointerPreview = { geometry: PptxGeometry } & (
  PptxPrintLayout | { regions?: never }
);

export interface PptxPrintLayout extends DrawingBatch {
  revision: number;
}

export interface PptxLayout extends DrawingBatch {
  id: number;
  revision: number;
  slide: string;
  diagnostics: string[];
  approximations: string[];
  reusedObjects: number;
}

export interface PptxPrintPaper {
  mode: "handout" | "notes";
  perPage: 1 | 2 | 3 | 4 | 6 | 9;
  order: "horizontal" | "vertical";
  orientation: "portrait" | "landscape";
  width: number;
  height: number;
  margin: number;
}

export type PptxOutputCommand =
  | {
      operation: "prepareImagePptx";
      key: string;
      preview?: string;
      encodedImages?: boolean;
    }
  | { operation: "mediaBytesPptx"; key: string }
  | { operation: "mediaSpanPptx"; key: string }
  | {
      operation: "imageKeysPptx";
      all: boolean;
      hidden: boolean;
      reveal?: never;
    }
  | {
      operation: "imageKeysPptx";
      all: false;
      hidden: false;
      reveal: { revision: number; slide: string; object: string };
    }
  | { operation: "previewKeysPptx"; revision: number; slide: string }
  | {
      operation: "previewPptx";
      revision: number;
      slide: string;
      profile: Record<string, string>;
      currentImages?: boolean;
    }
  | {
      operation: "previewOpacityPptx";
      revision: number;
      slide: string;
      action: "fillOpacity" | "strokeOpacity" | "imageOpacity";
      opacity: number;
      profile: Record<string, string>;
    }
  | ({
      operation: "previewShapeAdjustmentPptx";
      revision: number;
      slide: string;
      profile: Record<string, string>;
    } & Pick<
      Extract<PptxObjectEdit, { action: "shapeAdjustment" }>,
      "name" | "value"
    >)
  | {
      operation: "previewCropPptx";
      resizeFrame?: boolean;
      revision: number;
      slide: string;
      profile: Record<string, string>;
      crop: readonly [left: number, top: number, right: number, bottom: number];
    }
  | {
      operation: "printLayoutPptx";
      revision: number;
      all: boolean;
      hidden: boolean;
      paper?: PptxPrintPaper;
      profile: Record<string, string>;
    }
  | {
      operation: "exportPptxPdf";
      revision: number;
      all: boolean;
      hidden: boolean;
      paper?: PptxPrintPaper;
      profile: Record<string, string>;
      outputBytes?: number | undefined;
    };
