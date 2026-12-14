import {
  isTableSizeAction,
  isTextFrameAction,
} from "../core/pptx-object-edit.js";
import { PresentationInputError } from "./presentation-input-error.js";
import { assertPresentationSelection } from "./presentation-selection.js";
import type { PptxObjectEdit, PptxQuery } from "../core/pptx.js";
import type { PresentationCanvas } from "./presentation-canvas.js";
import type { PptxClient } from "./pptx.js";

import type { PptxTableStyle } from "../core/pptx-table-style.js";

export type TableStyleField =
  | { key: "id"; value: string }
  | { key: Exclude<keyof PptxTableStyle, "id">; value: boolean };
export type PresentationObjectChange =
  PptxObjectEdit | ({ action: "tableStyleField" } & TableStyleField);

export function createPresentationObjectEdits(
  client: PptxClient,
  surface: PresentationCanvas,
  profile: Record<string, string>,
  host: {
    state(): PptxQuery;
    changed(next: PptxQuery): Promise<void>;
    enqueue(write: () => Promise<void>, kind?: "input"): Promise<void>;
  },
) {
  async function apply(change: PptxObjectEdit) {
    const state = host.state();
    if (change.action === "visibility" && !change.hidden)
      await surface.prepareReveal(client, state, change);
    const next = await client.execute({
      operation: "editPptxObjects",
      revision: state.revision,
      change,
      profile,
    });
    await host.changed(next);
  }
  return {
    apply,
    edit(change: PresentationObjectChange, verify?: () => void) {
      if (
        change.action === "tableStyleField" ||
        change.action === "tableStyle"
      ) {
        const target = host.state();
        return host.enqueue(async () => {
          const current = host.state();
          const table = current.table;
          if (
            !table ||
            table.object !== target.table?.object ||
            current.slide !== target.slide ||
            current.editView.kind !== target.editView.kind ||
            current.editView.slide !== target.editView.slide
          )
            throw new PresentationInputError(
              "The selected objects have changed",
            );
          verify?.();
          if (table.style.reason || current.readOnlyReason)
            throw new PresentationInputError(
              table.style.reason || current.readOnlyReason,
            );
          if (change.action === "tableStyle") return apply(change);
          const settings = table.style.settings;
          if (settings[change.key] === change.value) return;
          const style = { ...settings, [change.key]: change.value };
          if (!table.style.choices.some((choice) => choice.id === style.id))
            throw new PresentationInputError("Unknown table style identity");
          await apply({
            action: "tableStyle",
            style,
            preserveDirectFormatting: true,
          });
        }, "input");
      }
      const target =
        isTextFrameAction(change.action) || isTableSizeAction(change.action)
          ? host.state().selection
          : undefined;
      const table = target && host.state().table;
      return host.enqueue(
        async () => {
          if (target) {
            const current = host.state();
            assertPresentationSelection(target, current.selection);
            if (
              table &&
              (table.firstRow !== current.table?.firstRow ||
                table.lastRow !== current.table?.lastRow ||
                table.firstColumn !== current.table?.firstColumn ||
                table.lastColumn !== current.table?.lastColumn)
            )
              throw new PresentationInputError(
                "The selected objects have changed",
              );
          }
          verify?.();
          await apply(change);
        },
        target || change.action === "strokeDash" ? "input" : undefined,
      );
    },
  };
}
