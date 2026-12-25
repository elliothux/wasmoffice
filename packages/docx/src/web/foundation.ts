import type { FramePresentation } from "@wasmoffice/web-core/frame";
import type {
  DocxEditCommand,
  DocxPresentation,
  DocxViewRequest,
} from "../core/docx-frame.js";
import type { EditState } from "../core/foundation.js";

export { pasteDocxCells, pasteDocxSelection } from "./clipboard-input.js";

export { checkDocxComment } from "../core/foundation.js";
export type * from "./foundation-types.js";
export {
  checkDocxHyperlink,
  checkDocxBookmark,
  highlightColors,
  DOCX_SOFT_BREAK,
  DOCX_PAGE_BREAK,
  DOCX_COLUMN_BREAK,
  listFormats,
  noteNumberFormats,
  sourceKinds,
} from "../core/foundation.js";

import type { EngineHandle } from "@wasmoffice/wasm";
import type { DocxCommand, DocxResult } from "../core/docx-command.js";
export type { DocxCommand, DocxResult } from "../core/docx-command.js";
export type { DocxInputLimits } from "../core/docx-input.js";
import { DocxWorkerSession } from "../headless.js";

import { checkViewCommand } from "@wasmoffice/web-core/view-mode";

const viewCommands = new Set<DocxCommand["operation"]>([
  "layout",
  "editState",
  "docxSelectionView",
  "selectionGeometry",
  "hitTest",
  "selectDocx",
  "selectAllDocx",
  "navigateDocx",
  "clipboard",
  "inspectDocxFull",
  "renderDocxTarget",
  "extractDocxBlocks",
  "searchDocxStructured",
  "tableClipboard",
  "findDocx",
  "overview",
  "revisions",
  "reviewView",
  "setReviewView",
  "contentControls",
  "tableFormula",
  "revisionGeometry",
  "comments",
  "navigateComment",
  "styles",
  "lists",
  "charts",
  "pictures",
  "shapes",
  "mathExpressions",
  "mathFractions",
  "mathScripts",
  "indexes",
  "pageSetup",
  "ruler",
  "runningArea",
  "notes",
  "noteNumbering",
  "bodyPageField",
  "sources",
  "tableOfContents",
  "tracking",
  "themeColors",
  "themeFonts",
  "watermark",
  "documentProtection",
  "exportPdf",
  "exportMarkup",
  "imagePixels",
  "imageSource",
  "cancelComposition",
  "addImage",
  "docxPageGeometryIndex",
  "compileDocxTemplate",
  "generateDocxTemplate",
  "compareDocx",
  "getDocxDiffPage",
  "docxDiffGeometry",
  "closeDocxDiff",
  "outlineDocx",
  "readDocxScope",
  "auditDocx",
]);

export class FoundationClient extends DocxWorkerSession {
  readOnly = false;
  private presentation: (() => DocxViewRequest) | undefined;
  private readonly frames = new WeakMap<
    EditState,
    FramePresentation<DocxPresentation>
  >();

  configurePresentation(view: () => DocxViewRequest): void {
    this.presentation = view;
  }

  takePresentation(
    state: EditState,
  ): FramePresentation<DocxPresentation> | undefined {
    const frame = this.frames.get(state);
    this.frames.delete(state);
    return frame;
  }

  protected override checkCommand(command: DocxCommand): void {
    checkViewCommand(this.readOnly, viewCommands, command.operation);
    super.checkCommand(command);
  }

  static override async open(
    engine: EngineHandle,
    workerUrl: URL,
    signal?: AbortSignal,
  ): Promise<FoundationClient> {
    return new FoundationClient(await this.connect(engine, workerUrl, signal));
  }
  override async execute<C extends DocxCommand>(
    command: C,
  ): Promise<DocxResult<C>> {
    this.checkCommand(command);
    if (this.presentation && presentsDocx(command)) {
      const frame = await this.dispatchFrame(command, this.presentation());
      this.frames.set(frame.state, frame.presentation);
      return frame.state as DocxResult<C>;
    }
    return super.execute(command);
  }
}

const docxFrameEdits = new Set<DocxEditCommand["operation"]>([
  "replaceRange",
  "setContentControl",
  "removeContentControl",
  "setBoundControlData",
  "setReviewView",
  "deleteDocx",
  "enterDocx",
  "tabDocx",
  "updateComposition",
  "commitComposition",
  "cancelComposition",
  "setCharacterFormat",
  "setParagraphFormat",
  "setHyperlink",
  "applyFormat",
  "undoDocx",
  "redoDocx",
  "editShape",
  "editPicture",
  "insertTable",
  "editTable",
  "setTableFormula",
  "drawingGesture",
  "insertInk",
  "pasteHtml",
  "pasteMarkdown",
  "pasteBodyFragment",
]);

function presentsDocx(command: DocxCommand): command is DocxEditCommand {
  return [...docxFrameEdits].some(
    (operation) => command.operation === operation,
  );
}
