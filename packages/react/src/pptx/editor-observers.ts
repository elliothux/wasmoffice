import type { PresentationEditor } from "@wasmoffice/pptx/web";
import type { PanelSlot } from "@wasmoffice/ui/types";

export function pptxCatalog(editor: PresentationEditor): readonly unknown[] {
  const q = editor.getSnapshot().data;
  return [
    q.slide,
    q.width,
    q.height,
    q.slideOrderReason,
    q.slideVisibilityReason,
    q.slides.map(({ id, hidden }) => [id, hidden]),
    q.sections.items.map(({ id, name, slides }) => [id, name, slides]),
  ];
}

export function observePptx(
  region: PanelSlot | "ribbon",
  editor: Pick<
    PresentationEditor,
    "getSnapshot" | "pendingDocumentCommands"
  > & {
    notes: Pick<PresentationEditor["notes"], "text">;
  },
  task?: string,
): readonly unknown[] | undefined {
  const snapshot = editor.getSnapshot();
  const q = snapshot.data;
  const selected = q.objects.find(({ id }) => id === q.selection.object);
  const target = [
    q.slide,
    q.editView.kind,
    q.selection.object,
    q.selection.mode,
  ];
  switch (region) {
    case "ribbon":
      return [
        q.editView.kind,
        q.editView.reason,
        q.slideLayout.current,
        q.editView.choices,
        q.slide,
        q.slides.length,
        q.slideOrderReason,
        q.groupReason,
        q.ungroupReason,
        q.readOnlyReason,
        q.formatting,
        selected?.kind,
        q.selection,
        q.mediaPlayback,
      ];
    case "actions":
      return [
        q.slide,
        q.editView.kind,
        q.slides.length,
        snapshot.recoveryNeeded,
      ];
    case "below-surface":
      return [
        q.slide,
        q.editView.kind,
        q.notes,
        editor.notes.text,
        snapshot.draft,
        snapshot.composition,
        editor.pendingDocumentCommands,
      ];
    case "properties":
      switch (task) {
        case "import":
          return [q.slide, q.slides.length, q.slideOrderReason];
        case "objects":
        case "insert":
          return [
            ...target,
            selected,
            q.selection,
            snapshot.revision,
            editor.pendingDocumentCommands,
            q.formatting,
            q.paragraph,
            q.table,
            q.textHyperlink,
            q.editView,
            q.groupReason,
            q.ungroupReason,
            q.transformFrame,
            q.themeColors,
            q.mediaPlayback,
          ];
        case "arrange":
          return [
            ...target,
            editor.pendingDocumentCommands,
            selected?.geometry,
            q.transformFrame,
            q.selection.objects,
            q.selection.objects.map(
              (id) => q.objects.find((item) => item.id === id)?.geometry,
            ),
            q.guides,
          ];
        case "find":
          return [
            editor.pendingDocumentCommands,
            q.slide,
            q.editView.kind,
            snapshot.revision,
          ];
        case "layout":
          return [q.slide, q.editView.kind, q.slideLayout, q.width, q.height];
        case "background":
          return [q.slide, q.background, q.themeColors];
        case "design":
          return [
            q.slide,
            q.editView,
            snapshot.revision,
            editor.pendingDocumentCommands,
            q.themeColors,
            q.themeFonts,
            q.width,
            q.height,
            q.slideSizeReason,
            q.firstSlideNumber,
            q.footer,
            q.formatting,
            q.paragraph,
          ];
        case "sections":
          return [q.slide, q.editView.kind, q.sections, q.slides];
        case "transitions":
          return [q.slide, q.editView.kind, q.transition];
        case "animations":
          return [
            ...target,
            q.selection.objects,
            q.animations,
            q.objects.map((item) => [item.id, item.name]),
          ];
        case "review":
          return [q.slide, q.editView.kind, q.comments];
        case "show":
          return [
            q.slide,
            q.editView.kind,
            q.customShows,
            q.slides,
            editor.pendingDocumentCommands,
          ];
        case "view":
          return [q.editView];
        case "guides":
          return [q.slide, q.editView.slide, q.guides, q.snapping];
        default:
          return undefined;
      }
    default:
      return [];
  }
}
