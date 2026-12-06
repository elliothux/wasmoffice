import type { PptxClient } from "./pptx.js";
import type { PptxObjectEdit, PptxQuery, PptxSelection } from "../core/pptx.js";
import {
  canTransformSelection,
  exitTextSelection,
  objectSelection,
} from "./presentation-selection.js";

type Actions = {
  select(selection: PptxSelection): Promise<void>;
  next(backward: boolean): Promise<void>;
  edit(change: PptxObjectEdit): Promise<void>;
  move(dx: number, dy: number): Promise<void>;
};

function command(event: KeyboardEvent, key: string): boolean {
  return (event.ctrlKey || event.metaKey) && event.key.toLowerCase() === key;
}

function activeObject(state: PptxQuery) {
  return state.objects.find((object) => object.id === state.selection.object);
}

function handlesSelectionKey(event: KeyboardEvent, mode: string): boolean {
  return (
    command(event, "a") ||
    (mode === "object" &&
      ((!event.altKey && command(event, "d")) ||
        [
          "Tab",
          "Enter",
          "Backspace",
          "Delete",
          "ArrowLeft",
          "ArrowRight",
          "ArrowUp",
          "ArrowDown",
        ].includes(event.key)))
  );
}

/** Read selection and capabilities in command order, after any preceding Tab or pointer input. */
async function applySelectionKey(
  event: KeyboardEvent,
  state: PptxQuery,
  readOnly: boolean,
  actions: Actions,
): Promise<void> {
  const active = activeObject(state);
  const selection = (id: string) => objectSelection(state, id, false);
  if (command(event, "a")) {
    if (state.selection.mode === "object") {
      const objects = state.objects
        .filter(
          (o) => o.canvasSelectable && o.parent === (active?.parent ?? ""),
        )
        .map((o) => o.id);
      return actions.select({ ...selection(objects.at(-1) ?? ""), objects });
    }
    if (active)
      return actions.select({
        ...selection(active.id),
        mode: "text",
        focus: active.text.length,
      });
    return;
  }
  if (state.selection.mode !== "object") return;
  if (event.key === "Tab") return actions.next(event.shiftKey);
  if (event.key === "Enter") {
    if (active && !active.textReadOnlyReason)
      return actions.select({ ...selection(active.id), mode: "text" });
    return;
  }
  const objects = state.objects.filter((o) =>
    state.selection.objects.includes(o.id),
  );
  if (
    readOnly ||
    !objects.length ||
    objects.some((o) => o.parent !== objects[0]!.parent)
  )
    return;
  if (command(event, "d")) {
    if (objects.every((o) => !o.duplicateReason))
      return actions.edit({ action: "duplicate", dx: 18, dy: 18 });
    return;
  }
  if (event.key === "Delete" || event.key === "Backspace") {
    if (objects.every((o) => !o.deleteReason))
      return actions.edit({ action: "delete" });
    return;
  }
  if (canTransformSelection(objects, "move")) {
    const step = event.shiftKey ? 10 : 1;
    return actions.move(
      event.key === "ArrowLeft" ? -step : event.key === "ArrowRight" ? step : 0,
      event.key === "ArrowUp" ? -step : event.key === "ArrowDown" ? step : 0,
    );
  }
}

export function bindPresentationKeys(
  input: HTMLTextAreaElement,
  signal: AbortSignal,
  client: PptxClient,
  host: Omit<Actions, "next"> & {
    state(): PptxQuery;
    available(): boolean;
    layoutId(): number;
    changed(state: PptxQuery, relayout?: boolean): Promise<void>;
    cancel(): Promise<void>;
    pointerActive(): boolean;
    enterText(operation: () => Promise<void>): void;
    run(operation: () => Promise<void>, recover?: boolean): void;
  },
): void {
  const escape = async (pointerActive: boolean) => {
    await host.cancel();
    const state = host.state();
    if (pointerActive) return host.changed(state, true);
    await host.changed(
      await client.execute({
        operation: "selectPptx",
        revision: state.revision,
        ...exitTextSelection(state),
      }),
      true,
    );
  };
  const next = async (backward: boolean) =>
    host.changed(
      await client.execute({
        operation: "navigatePptx",
        revision: host.state().revision,
        layoutId: host.layoutId(),
        direction: backward ? "previous" : "next",
        extend: false,
      }),
    );
  input.addEventListener(
    "keydown",
    (event) => {
      if (event.isComposing) return;
      if (event.key === "Escape") {
        event.preventDefault();
        const pointerActive = host.pointerActive();
        host.run(() => escape(pointerActive), true);
      } else if (
        !event.defaultPrevented &&
        host.available() &&
        handlesSelectionKey(event, host.state().selection.mode)
      ) {
        event.preventDefault();
        const target = event.key === "Enter" && activeObject(host.state());
        const run =
          target && !target.textReadOnlyReason ? host.enterText : host.run;
        run(() =>
          applySelectionKey(event, host.state(), client.readOnly, {
            ...host,
            next,
          }),
        );
      }
    },
    { signal },
  );
}
