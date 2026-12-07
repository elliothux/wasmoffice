import { useCallback, useEffect, useRef, useState } from "react";
import type { SpreadsheetEditor } from "../web/spreadsheet-editor.js";
import type { XlsxPicture, XlsxShape } from "../web/xlsx.js";
import type { EditorController, UiSnapshot } from "./context.js";

type Drawing = XlsxPicture | XlsxShape;
type Catalog<T> = {
  revision: number;
  sheet: string;
  reason: string;
  items: T[];
};
type View<T> = {
  catalog?: Catalog<T>;
  draft?: T | undefined;
  selection?: string | undefined;
};

function selectedId(editor: SpreadsheetEditor, kind: "pictures" | "shapes") {
  return editor.currentLayout?.objects.find(
    (item) =>
      item.selected &&
      (kind === "pictures"
        ? item.kind === "picture"
        : item.kind !== "picture" &&
          item.kind !== "chart" &&
          item.kind !== "slicer" &&
          item.kind !== "timeline"),
  )?.id;
}

function retainFields<T extends object>(previous: T, draft: T, next: T): T {
  const result = { ...next };
  for (const key in next) {
    if (Object.is(previous[key], next[key])) result[key] = draft[key];
  }
  return result;
}

function refreshDraft<T extends Drawing>(previous: T, draft: T, next: T): T {
  const result = retainFields(previous, draft, next);
  if (
    "insets" in result &&
    "insets" in previous &&
    "insets" in draft &&
    "insets" in next
  )
    result.insets = retainFields(previous.insets, draft.insets, next.insets);
  if (
    "crop" in result &&
    "crop" in previous &&
    "crop" in draft &&
    "crop" in next
  )
    result.crop = next.crop.map((value, index) =>
      value === previous.crop[index] ? (draft.crop[index] ?? value) : value,
    );
  return result;
}

export function useXlsxDrawingCatalog<T extends Drawing>(
  controller: EditorController,
  state: UiSnapshot,
  editor: SpreadsheetEditor,
  kind: "pictures" | "shapes",
  read: (commit?: boolean) => Promise<Catalog<T>>,
  targetId?: string,
  onTargetChange?: (id: string) => void,
) {
  const [view, setView] = useState<View<T>>({});
  const sheet = editor.currentState.sheet;
  const revision = state.document?.revision;
  const selection = selectedId(editor, kind);
  const previousSelection = useRef(selection);
  useEffect(() => {
    const previous = previousSelection.current;
    previousSelection.current = selection;
    // Opening can precede selection acknowledgment. Follow subsequent native selections.
    if (
      targetId &&
      selection &&
      selection !== targetId &&
      selection !== previous
    )
      onTargetChange?.(selection);
  }, [selection, targetId, onTargetChange]);
  const catalog = view.catalog?.sheet === sheet ? view.catalog : undefined;
  const stale = catalog?.revision !== revision || !catalog;
  const shouldRefresh =
    stale &&
    !state.loading &&
    !state.document?.recoveryNeeded &&
    (targetId !== undefined ||
      view.catalog !== undefined ||
      selection !== undefined);

  const install = useCallback(
    (
      next: Catalog<T>,
      requestedSheet: string,
      mode: "passive" | "reset" | "last",
    ) => {
      const current = editor.currentState;
      if (
        next.sheet !== requestedSheet ||
        next.sheet !== current.sheet ||
        next.revision !== current.revision
      )
        return;
      const selection = selectedId(editor, kind);
      setView((view) => {
        const sameSheet = view.catalog?.sheet === next.sheet;
        const target =
          sameSheet && (selection === undefined || selection === view.selection)
            ? view.draft?.id
            : selection;
        const item =
          targetId !== undefined
            ? next.items.find((entry) => entry.id === targetId)
            : ((mode === "last"
                ? next.items.at(-1)
                : next.items.find((item) => item.id === target)) ??
              next.items[0]);
        const previous = sameSheet
          ? view.catalog?.items.find((entry) => entry.id === item?.id)
          : undefined;
        const draft =
          mode === "passive" && item && previous && view.draft?.id === item.id
            ? refreshDraft(previous, view.draft, item)
            : item;
        return { catalog: next, selection, draft };
      });
    },
    [editor, kind, targetId],
  );

  useEffect(() => {
    if (!shouldRefresh) return;
    let active = true;
    async function refresh() {
      try {
        const next = await read(false);
        if (active) install(next, sheet, "passive");
      } catch (error) {
        if (active) controller.report(error);
      }
    }
    void refresh();
    return () => {
      active = false;
    };
  }, [controller, read, sheet, revision, shouldRefresh, install]);

  useEffect(() => {
    if (stale || targetId !== undefined) return;
    setView((view) => {
      if (view.catalog?.sheet !== sheet || view.selection === selection)
        return view;
      const item = view.catalog.items.find((item) => item.id === selection);
      return {
        ...view,
        selection,
        draft: item && item.id !== view.draft?.id ? item : view.draft,
      };
    });
  }, [sheet, selection, stale, targetId]);

  return {
    catalog,
    draft: catalog ? view.draft : undefined,
    stale,
    setDraft: (draft: T | undefined) => setView((view) => ({ ...view, draft })),
    load: async (last = false) => {
      const sheet = editor.currentState.sheet;
      install(await read(), sheet, last ? "last" : "reset");
    },
  };
}
