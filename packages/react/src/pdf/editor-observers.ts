import type { PdfEditor } from "@wasmoffice/pdf/web";
import type { Product } from "@wasmoffice/ui/types";

export function pdfCatalog(editor: PdfEditor): readonly unknown[] {
  const q = editor.snapshot;
  return [q.page, q.pages.map(({ id }) => id)];
}

export const observePdf: NonNullable<Product<PdfEditor>["observe"]> = (
  region,
  editor,
  task,
) => {
  const snapshot = editor.getSnapshot();
  const d = snapshot.data;
  const q = d.query;
  const draft = [d.property, d.propertyReason, d.applying, snapshot.draft];
  switch (region) {
    case "ribbon":
      return [
        ...draft,
        d.marqueeMode,
        d.readingMode,
        q.readOnlyReason,
        q.pageOrderReason,
        q.canRotatePages,
        !!snapshot.busy,
        !!snapshot.blocking,
      ];
    case "before-surface":
      return [d.marqueeMode, ...draft];
    case "properties":
      switch (task) {
        case "search":
          return [
            d.matches,
            d.matchIndex,
            d.searching,
            d.searchQuery,
            d.searchPage,
            ...draft,
          ];
        case "reading":
          return [d.readingMode, q.page, q.pages.length, ...draft];
        case "redaction":
          return [d.marqueeMode, q.page, ...draft];
        case "content":
          return [...draft, q.readOnlyReason];
        case "annotations":
          return [...draft, q.page, q.annotations, q.readOnlyReason];
        case "forms":
          return [...draft, q.page, q.fields, q.readOnlyReason];
        case "pages":
          return [
            ...draft,
            q.page,
            q.pages,
            q.pageOrderReason,
            q.readOnlyReason,
          ];
        default:
          return [...draft, snapshot.revision];
      }
    default:
      return [];
  }
};
