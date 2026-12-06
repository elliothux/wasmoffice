import { useLayoutEffect, useRef } from "react";
import { CommitNumberInput } from "@open-document/ui/commit-number-input";
import { messages } from "@open-document/ui/messages";
import type { SpreadsheetEditor } from "../web/spreadsheet-editor.js";
import type { EditorController, UiSnapshot } from "./context.js";

export function XlsxDrawingAngle({
  controller,
  state,
  editor,
  disabled,
  targetId,
}: {
  controller: EditorController;
  state: UiSnapshot;
  editor: SpreadsheetEditor;
  disabled: boolean;
  targetId?: string | undefined;
}) {
  const sheet = editor.currentState.sheet;
  const layout = editor.currentLayout;
  const drawing =
    layout?.sheet === sheet
      ? layout.objects.find((item) =>
          targetId === undefined ? item.selected : item.id === targetId,
        )
      : undefined;
  const scope = JSON.stringify([
    state.document?.documentId,
    sheet,
    drawing?.id,
    targetId,
  ]);
  const activeScope = useRef<symbol>(undefined);
  useLayoutEffect(() => {
    const owner = Symbol();
    activeScope.current = owner;
    return () => {
      editor.objects.anglePreview.finish(owner);
      activeScope.current = undefined;
    };
  }, [controller, editor, scope]);

  useLayoutEffect(() => {
    if (activeScope.current)
      editor.objects.anglePreview.refresh(activeScope.current);
  }, [editor, layout]);

  if (drawing?.rotation === undefined) return null;
  const t = messages(state.locale);
  return (
    <label key={scope}>
      {t.objectAngle}
      <CommitNumberInput
        value={Number((drawing.rotation / 60000).toFixed(6))}
        min={-360}
        max={360}
        step="any"
        disabled={
          !drawing.canRotate || state.loading || !!state.document?.stopped
        }
        readOnly={disabled}
        pendingCommands={state.document?.busy}
        preserveFocusedDraft
        revision={state.document?.revision}
        onDraftChange={(angle) => {
          const owner = activeScope.current;
          if (!owner) return;
          if (angle === null) editor.objects.anglePreview.finish(owner);
          else
            editor.objects.anglePreview.update(
              owner,
              drawing.id,
              angle,
              (error) => controller.report(error),
            );
        }}
        apply={(angle) => {
          const scopeAtSubmit = activeScope.current;
          const target = controller.commands.captureTarget();
          if (!scopeAtSubmit || !target) return;
          const selectedId = editor.currentLayout?.objects.find(
            (item) => item.selected,
          )?.id;
          const write = editor.objects.setRotation(drawing.id, angle, () => {
            controller.commands.assertTarget(target);
            const current = editor.currentLayout;
            const item =
              current?.sheet === sheet
                ? current.objects.find((object) => object.id === drawing.id)
                : undefined;
            if (
              activeScope.current !== scopeAtSubmit ||
              controller.getUiSnapshot().file?.editor !== editor ||
              editor.currentState.sheet !== sheet ||
              item?.rotation === undefined ||
              !item.canRotate ||
              (targetId === undefined
                ? !item.selected
                : current?.objects.find((object) => object.selected)?.id !==
                  selectedId)
            )
              throw new Error(t.targetChanged);
          });
          editor.objects.anglePreview.finish(scopeAtSubmit, write);
          controller.run(() => write);
          return write;
        }}
      />
    </label>
  );
}
