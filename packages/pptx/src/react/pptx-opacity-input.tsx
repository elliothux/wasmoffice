import { useId, useLayoutEffect, useRef } from "react";
import { CommitNumberInput } from "@open-document/ui/commit-number-input";
import { messages } from "@open-document/ui/messages";
import type { PresentationEditor } from "../web/presentation-editor.js";
import { pptxReason } from "../web/presentation-messages.js";
import { PresentationInputError } from "../web/presentation-input-error.js";
import { assertPresentationSelection } from "../web/presentation-selection.js";
import type { EditorController, UiSnapshot } from "./context.js";

export function PptxOpacityInput({
  action,
  value,
  reason,
  editor,
  controller,
  state,
}: {
  action: "fillOpacity" | "strokeOpacity" | "imageOpacity";
  value: number | null;
  reason: string | undefined;
  editor: PresentationEditor;
  controller: EditorController;
  state: UiSnapshot;
}) {
  const id = useId();
  const owner = useRef(Symbol()).current;
  useLayoutEffect(
    () => () => editor.appearancePreview.finish(owner),
    [editor, owner],
  );
  const t = messages(state.locale);
  const label = action === "imageOpacity" ? t.opacityPercent : t[action];
  const { data, revision, busy } = editor.getSnapshot();
  const { selection } = data;
  return (
    <div>
      <label>
        {label}
        <CommitNumberInput
          label={label}
          describedBy={reason ? id : undefined}
          value={value === null ? null : Math.round(value * 100000) / 1000}
          min={0}
          max={100}
          step={0.001}
          placeholder={t.mixed}
          disabled={!!reason}
          readOnly={state.saving}
          pendingCommands={state.saving ? undefined : busy}
          revision={revision}
          onDraftChange={(percent) => {
            if (percent === null) editor.appearancePreview.finish(owner);
            else
              editor.appearancePreview.update(
                owner,
                selection,
                {
                  operation: "previewOpacityPptx",
                  action,
                  opacity: percent / 100,
                },
                (error) => controller.report(error),
              );
          }}
          apply={(percent) => {
            const write = editor.editObjects(
              { action, opacity: percent / 100 },
              () => {
                const current = editor.getSnapshot().data;
                assertPresentationSelection(selection, current.selection);
                if (data === current) return;
                for (const object of current.objects) {
                  if (!selection.objects.includes(object.id)) continue;
                  const reason =
                    action === "imageOpacity"
                      ? object.picture.opacityReason
                      : object.appearance[
                          action === "fillOpacity"
                            ? "fillOpacityReason"
                            : "strokeOpacityReason"
                        ];
                  if (reason) throw new PresentationInputError(reason);
                }
              },
            );
            editor.appearancePreview.finish(owner, write);
            controller.run(() => write);
            return write;
          }}
        />
      </label>
      {reason && <p id={id}>{pptxReason(state.locale, reason)}</p>}
    </div>
  );
}
