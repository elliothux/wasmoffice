import type { DocumentEditor } from "@wasmoffice/docx/web";
import type { Product } from "@wasmoffice/ui/types";

export const observeDocx: NonNullable<Product<DocumentEditor>["observe"]> = (
  region,
  editor,
  task,
) => {
  const snapshot = editor.getSnapshot();
  const { data } = snapshot;
  const formatting = data.formatting;
  switch (region) {
    case "ribbon": {
      const focus = data.selection?.focus;
      const line = editor.layout.semantics[snapshot.page]?.lines.find(
        (item) => item.paragraph === focus?.paragraph,
      );
      return [formatting, line?.container, data.selection];
    }
    case "before-surface":
      return [data.selection, snapshot.revision, snapshot.page, snapshot.zoom];
    case "status":
      return [snapshot.revision, snapshot.pageCount];
    case "properties":
      switch (task) {
        case "find":
          return [snapshot.revision];
        case "review":
          return [
            snapshot.page,
            snapshot.selection,
            snapshot.draft,
            data,
            snapshot.composition,
            snapshot.dragging,
            snapshot.paused,
            snapshot.recoveryNeeded,
            editor.review.getShownRevision(),
          ];
        case "font":
          return [formatting, data.selection, snapshot.revision, snapshot.busy];
        case "paragraph":
          return [
            formatting?.paragraph,
            formatting?.paragraphReason,
            data.selection,
            data.defaultTabStop,
            snapshot.revision,
            snapshot.busy,
          ];
        default:
          return undefined;
      }
    default:
      return [];
  }
};
