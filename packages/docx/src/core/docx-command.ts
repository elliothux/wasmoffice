import type {
  DocxInternalOperation,
  DocxPublicOperation,
  ProtocolDocxPublicCommand,
  ProtocolDocxRequestMap,
  ProtocolDocxResultMap,
} from "./protocol.generated.js";
import { docxFormatCommands } from "./docx-command-format.js";
import { docxEditingCommands } from "./docx-command-editing.js";
import { docxPreviewCommands } from "./docx-command-preview.js";
import { docxSelectionCommands } from "./docx-command-selection.js";
import { docxInkCommands } from "./docx-command-ink.js";
import { docxMathCommands } from "./docx-command-math.js";
import { docxClipboardCommands } from "./docx-command-clipboard.js";
import { docxFieldsCommands } from "./docx-command-fields.js";
import { docxPageCommands } from "./docx-command-page.js";
import { docxReviewCommands } from "./docx-command-review.js";
import { docxP26P28Commands } from "./docx-p26-p28.js";
import { docxP31P35Commands } from "./docx-p31-p35.js";
import { docxP36Commands } from "./docx-p36.js";
import { docxP40P43Commands } from "./docx-p40-p43.js";
import type { PageLayout, LayoutPreparation } from "./preview.js";

export const docxCommands = {
  ...docxFormatCommands,
  ...docxEditingCommands,
  ...docxPreviewCommands,
  ...docxSelectionCommands,
  ...docxInkCommands,
  ...docxMathCommands,
  ...docxClipboardCommands,
  ...docxFieldsCommands,
  ...docxPageCommands,
  ...docxReviewCommands,
  ...docxP26P28Commands,
  ...docxP31P35Commands,
  ...docxP36Commands,
  ...docxP40P43Commands,
};

export type DocxCommand = {
  [Operation in keyof typeof docxCommands]: {
    operation: Operation;
  } & Parameters<(typeof docxCommands)[Operation]>[1];
}[keyof typeof docxCommands];

type AssertExactDocxOperations = [DocxCommand["operation"]] extends [
  DocxPublicOperation,
]
  ? [DocxPublicOperation] extends [DocxCommand["operation"]]
    ? true
    : never
  : never;
const _assertDocxOperations: AssertExactDocxOperations = true;
void _assertDocxOperations;

type DocxAllOperation = DocxPublicOperation | DocxInternalOperation;
type AssertExactDocxProtocolMaps = [keyof ProtocolDocxRequestMap] extends [
  DocxAllOperation,
]
  ? [DocxAllOperation] extends [keyof ProtocolDocxRequestMap]
    ? [keyof ProtocolDocxResultMap] extends [DocxAllOperation]
      ? [DocxAllOperation] extends [keyof ProtocolDocxResultMap]
        ? [ProtocolDocxPublicCommand["operation"]] extends [DocxPublicOperation]
          ? [DocxPublicOperation] extends [
              ProtocolDocxPublicCommand["operation"],
            ]
            ? true
            : never
          : never
        : never
      : never
    : never
  : never;
const _assertDocxProtocolMaps: AssertExactDocxProtocolMaps = true;
void _assertDocxProtocolMaps;

// Commands whose TS wrappers transform, rename, default, or flatten arguments before calling the wire protocol.
type DocxAdaptedOperation =
  | "addImage"
  | "applyFormat"
  | "clipboard"
  | "createStyle"
  | "drawingGesture"
  | "editChart"
  | "editMath"
  | "editMathFraction"
  | "editMathScript"
  | "editPicture"
  | "editRuler"
  | "editShape"
  | "editTable"
  | "eraseInk"
  | "exportMarkup"
  | "findDocx"
  | "imageSource"
  | "insertInk"
  | "layout"
  | "markupImages"
  | "navigateDocx"
  | "pageSetup"
  | "pasteHtml"
  | "pasteMarkdown"
  | "previewInk"
  | "revisionGeometry"
  | "selectedText"
  | "setCharacterFormat"
  | "setDocumentProtection"
  | "setParagraphFormat"
  | "setTracking"
  | "setWatermark"
  | "shape"
  | "tabDocx"
  | "tableClipboard"
  | "updateListLevel";
type DocxDirectOperation = Exclude<DocxPublicOperation, DocxAdaptedOperation>;
type DocxCmdArg<K extends DocxDirectOperation> = Parameters<
  (typeof docxCommands)[K]
>[1] extends undefined
  ? Record<never, never>
  : Parameters<(typeof docxCommands)[K]>[1];
type DocxRequestMismatches = {
  [K in DocxDirectOperation]: DocxCmdArg<K> extends ProtocolDocxRequestMap[K]
    ? never
    : K;
}[DocxDirectOperation];
const _assertDocxDirectRequests: { [K in DocxRequestMismatches]: true } = {};
void _assertDocxDirectRequests;

export type DocxResult<C extends DocxCommand> = C extends {
  operation: "layout";
}
  ? "prepareImages" extends keyof C
    ? C extends { prepareImages?: false | undefined }
      ? PageLayout
      : LayoutPreparation
    : PageLayout
  : ReturnType<(typeof docxCommands)[C["operation"]]>;
