import type { DocumentHost } from "./document-host.js";
import type { FoundationClient } from "./foundation.js";
import type { DocxTableEdit } from "../core/foundation.js";

/** Table commands retain the editor's existing source transaction and queue. */
export function createDocumentTables(
  client: FoundationClient,
  profile: Record<string, string>,
  host: DocumentHost,
) {
  return {
    tableFormula() {
      return host.read(() =>
        client.execute({
          operation: "tableFormula",
          revision: host.snapshot().revision,
        }),
      );
    },
    setTableFormula(instruction: string, verifyTarget?: () => void) {
      return host.edit(() => {
        verifyTarget?.();
        return client.execute({
          operation: "setTableFormula",
          revision: host.snapshot().revision,
          instruction,
        });
      });
    },
    insertTable(
      rows: number,
      cols: number,
      verifyTarget?: () => void,
    ): Promise<void> {
      return host.edit(() => {
        verifyTarget?.();
        return client.execute({
          operation: "insertTable",
          revision: host.snapshot().revision,
          selection: host.selection(),
          rows: rows,
          columns: cols,
          profile: profile,
        });
      });
    },
    editTable(change: DocxTableEdit, verifyTarget?: () => void): Promise<void> {
      return host.edit(() => {
        verifyTarget?.();
        return client.execute({
          operation: "editTable",
          revision: host.snapshot().revision,
          selection: host.selection(),
          change,
          profile: profile,
        });
      });
    },
  };
}
