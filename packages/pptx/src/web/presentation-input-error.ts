import type { PptxObjectEdit, PptxSlideEdit } from "../core/pptx.js";
import {
  isTableSizeAction,
  isTextFrameAction,
} from "../core/pptx-object-edit.js";
import { DocumentError } from "@open-document/wasm/abi/session";

/** Input rejected before a document change, so editing can continue. */
export class PresentationInputError extends Error {}

/** The Worker rejected these inputs before committing the edit. */
class RejectedPresentationEdit extends DocumentError {}

function rejectPresentationInput(error: DocumentError): never {
  throw new RejectedPresentationEdit(
    error.code,
    error.message,
    error.part,
    error.offset,
    error.stage,
    { cause: error, resource: error.resource },
  );
}

/** Inspecting source slides has not changed the destination document. */
export function rethrowImportInspectionError(error: unknown): never {
  if (
    error instanceof DocumentError &&
    (error.code.startsWith("malformed-") ||
      error.code.startsWith("unsupported-") ||
      [
        "protected-content",
        "invalid-image",
        "invalid-slide",
        "missing-part",
        "limit-exceeded",
      ].includes(error.code))
  )
    rejectPresentationInput(error);
  throw error;
}

export function rethrowRejectedEdit(
  action: PptxObjectEdit["action"] | PptxSlideEdit["action"],
  error: unknown,
): never {
  if (!(error instanceof DocumentError)) throw error;
  // These operations fit the proposed shape before committing its XML or history.
  if (
    (action === "insert" ||
      action === "shapeType" ||
      action === "shapeAdjustment") &&
    error.code === "layout-overflow" &&
    error.message === "Text exceeds the fixed frame"
  )
    rejectPresentationInput(error);
  if (
    isTextFrameAction(action) &&
    ((error.code === "invalid-operation" &&
      error.message === "Text margins leave no usable frame") ||
      (error.code === "invalid-transform" &&
        error.message === "Cell margins leave no text width") ||
      (error.code === "layout-overflow" &&
        error.message === "Text exceeds the fixed frame"))
  )
    rejectPresentationInput(error);
  if (
    action === "tableStyle" &&
    (error.code === "unsupported-table" ||
      (error.code === "protected-content" &&
        error.message === "Extended table cell formatting is protected"))
  )
    rejectPresentationInput(error);
  // The table candidate is validated and fitted before its source is committed.
  if (
    isTableSizeAction(action) &&
    ((error.code === "limit-exceeded" &&
      [
        "Table extent exceeds 14400 points",
        "Table height exceeds budget",
      ].includes(error.message)) ||
      (error.code === "protected-content" &&
        [
          "Table cell margins leave no text width",
          "Cell margins leave no vertical text width",
        ].includes(error.message)) ||
      (error.code === "invalid-transform" &&
        error.message === "Native table dimensions must remain positive"))
  )
    rejectPresentationInput(error);
  const paragraph =
    (action === "textParagraph" || action === "masterParagraphStyle") &&
    error.code === "invalid-style" &&
    error.message === "Paragraph has no usable line area";
  const bounds =
    (action === "imageCrop" ||
      action === "imageInsets" ||
      action === "backgroundImageInsets" ||
      action === "backgroundImageFormat" ||
      action === "imageMode" ||
      action === "imageFillMode") &&
    error.code === "limit-exceeded" &&
    error.message === "Cropped picture exceeds drawing bounds";
  if (
    action === "imageCrop" &&
    ((error.code === "invalid-transform" &&
      error.message === "Invalid PPTX object size") ||
      (error.code === "protected-content" &&
        error.message ===
          "Canvas crop requires a stretched picture that rotates with its frame and has no destination insets"))
  )
    rejectPresentationInput(error);
  const inheritedFill =
    action === "imageFillMode" &&
    error.code === "protected-content" &&
    error.message === "Set a local image fill before changing its mode";
  const copyProtection =
    action === "copy" &&
    error.code === "protected-content" &&
    (error.message === "Slide identity extensions require copying support" ||
      error.message === "Slide object copying is locked");
  if (
    action === "animations" &&
    error.code === "protected-content" &&
    [
      "These effects overlap on the same object property. Choose After previous or increase the delay.",
      "Animation requires a local shape or picture",
      "Media animation requires playable embedded media",
    ].includes(error.message)
  )
    rejectPresentationInput(error);
  const visibility =
    action === "visibility" &&
    [
      "limit-exceeded",
      "invalid-object",
      "invalid-slide",
      "protected-content",
      "invalid-image",
    ].includes(error.code);
  if (paragraph || bounds || inheritedFill || copyProtection || visibility) {
    rejectPresentationInput(error);
  }
  throw error;
}

/** These input errors allow editing to resume after the preview is cancelled. */
export function rejectedTransformError(error: unknown): unknown {
  return error instanceof DocumentError &&
    (error.code === "invalid-transform" ||
      error.code === "layout-overflow" ||
      error.code === "protected-content")
    ? new PresentationInputError(error.message)
    : error;
}

export function isPresentationInputError(error: unknown): boolean {
  return (
    error instanceof PresentationInputError ||
    error instanceof RejectedPresentationEdit ||
    (error instanceof DocumentError &&
      [
        "read-only-view",
        "stale-selection",
        "hidden-object",
        "target-changed",
        "stale-search",
        "invalid-chart-input",
        "invalid-size",
        "invalid-image-rectangle",
        "invalid-image-tile",
      ].includes(error.code))
  );
}
