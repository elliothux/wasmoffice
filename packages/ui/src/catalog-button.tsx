import type { ComponentPropsWithoutRef } from "react";
import type { EditorController } from "./controller.js";
import { useEditorSlice } from "./use-editor-slice.js";

export function useCatalogLocked(
  controller: EditorController,
  navigation = false,
): boolean {
  return useEditorSlice(
    controller.store,
    "interactionLock",
    (lock) => lock.disabled || (!navigation && lock.recoveryNeeded),
  );
}

export function CatalogButton({
  controller,
  disabled,
  navigation = false,
  ...props
}: ComponentPropsWithoutRef<"button"> & {
  controller: EditorController;
  navigation?: boolean;
}) {
  const locked = useCatalogLocked(controller, navigation);
  return <button {...props} disabled={disabled || locked} />;
}
