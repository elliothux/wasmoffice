import type { EditorController } from "./controller.js";
import { interactionLock } from "./editor-slices.js";
import type { EditorHost, PanelProps } from "./types.js";

export function getPanel<E extends EditorHost>(
  controller: EditorController<E>,
  portal: HTMLElement,
  task = controller.store.get("inspector"),
  lock: "normal" | "edit" | "properties" = "normal",
): PanelProps<E> | undefined {
  const state = controller.getUiSnapshot();
  const file = state.file;
  if (!file) return undefined;
  const { disabled, editDisabled } = interactionLock(state);
  return {
    controller,
    state,
    file,
    disabled:
      lock === "edit"
        ? editDisabled
        : disabled || (lock === "properties" && state.mode === "view"),
    workspace: {
      task: task?.id,
      taskSelection: task?.selection,
      portal,
      showTask: controller.showTask,
    },
  };
}
