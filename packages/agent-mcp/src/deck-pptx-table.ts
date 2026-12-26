import type { ResolvedTableElement } from "@wasmoffice/agent-core";
import type { Pptx } from "@wasmoffice/node";
import type { PptxCommand } from "@wasmoffice/pptx/core";

/**
 * Populate native PPTX table cell text and formatting sequentially using
 * PPTX's linearized UTF-16 table cell offset model (`table-selection.mbt`).
 */
export async function populateNativeTableCells(
  pptx: Pptx,
  slideId: string,
  tableId: string,
  tableData: ResolvedTableElement,
  profile: Record<string, string>,
  warnings: string[],
  signal?: AbortSignal,
): Promise<number> {
  const callOpts = signal !== undefined ? { signal } : undefined;
  let applied = 0;
  let offset = 0;

  for (let r = 0; r < tableData.rows.length; r += 1) {
    const row = tableData.rows[r];
    if (!row) continue;
    for (let c = 0; c < row.length; c += 1) {
      const cell = row[c];
      if (!cell) continue;
      const cellText = cell.text;
      try {
        await pptx.execute(
          {
            operation: "selectPptx",
            revision: pptx.revision,
            slide: slideId,
            object: tableId,
            objects: [tableId],
            mode: "text",
            anchor: offset,
            focus: offset,
          } as PptxCommand,
          callOpts,
        );
        if (cellText.length > 0) {
          await pptx.execute(
            {
              operation: "replacePptx",
              revision: pptx.revision,
              text: cellText,
              profile,
            } as PptxCommand,
            callOpts,
          );
          applied += 1;
        }
        const cellEnd = offset + cellText.length;
        await pptx.execute(
          {
            operation: "selectPptx",
            revision: pptx.revision,
            slide: slideId,
            object: tableId,
            objects: [tableId],
            mode: "text",
            anchor: offset,
            focus: cellEnd,
          } as PptxCommand,
          callOpts,
        );
        if (cell.fill) {
          await pptx.execute(
            {
              operation: "editPptxObjects",
              revision: pptx.revision,
              change: { action: "fill", color: cell.fill.hex6 },
              profile,
            } as PptxCommand,
            callOpts,
          );
        }
        await pptx.execute(
          {
            operation: "editPptxObjects",
            revision: pptx.revision,
            change: {
              action: "textFormat",
              format: {
                font: cell.font,
                size: cell.sizePt,
                bold: cell.bold,
                color: cell.color.hex6,
              },
            },
            profile,
          } as PptxCommand,
          callOpts,
        );
        await pptx.execute(
          {
            operation: "editPptxObjects",
            revision: pptx.revision,
            change: { action: "textAlign", alignment: cell.align },
            profile,
          } as PptxCommand,
          callOpts,
        );
      } catch (err) {
        warnings.push(
          `Table cell [${r},${c}] populate warning: ${err instanceof Error ? err.message : String(err)}`,
        );
      }
      offset += cellText.length + 1;
    }
  }
  return applied;
}
