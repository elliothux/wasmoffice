import { hasMultipleAreas } from "./xlsx-selection.js";
import type { SpreadsheetEditor } from "../web/spreadsheet-editor.js";
import type { EditorController, UiSnapshot } from "./context.js";
import { XlsxTextColumns } from "./xlsx-text-columns.js";
import { XlsxDuplicates } from "./xlsx-duplicates.js";
import { XlsxConsolidate } from "./xlsx-consolidate.js";
import { XlsxSubtotal } from "./xlsx-subtotal.js";
import { XlsxGoalSeek, XlsxIteration } from "./xlsx-what-if.js";

export function XlsxDataTools(props: {
  editor: SpreadsheetEditor;
  controller: EditorController;
  state: UiSnapshot;
  disabled: boolean;
}) {
  const { sheet, selection } = props.editor.currentState;
  const { iterate, maxIterations, maxChange } =
    props.editor.currentState.iteration;
  const key = `${props.state.document?.documentId}:${sheet}:${selection.address}:${hasMultipleAreas(selection)}`;
  return (
    <>
      <XlsxTextColumns key={`columns:${key}`} {...props} />
      <XlsxDuplicates key={`duplicates:${key}`} {...props} />
      <XlsxSubtotal key={`subtotal:${key}`} {...props} />
      <XlsxGoalSeek key={`goal:${key}`} {...props} />
      <XlsxIteration
        key={`iteration:${props.state.document?.documentId}:${iterate}:${maxIterations}:${maxChange}`}
        {...props}
      />
      <XlsxConsolidate
        key={`consolidate:${props.state.document?.documentId}:${props.editor.currentState.sheet}`}
        {...props}
      />
    </>
  );
}
