import { bindClipboard } from "@open-document/web-core/clipboard";
import type { PdfView } from "./pdf-view.js";
import type { PdfViewer } from "./pdf-viewer.js";

/** Keyboard and clipboard events retain the viewer's serialized input queue. */
export function bindPdfKeyboard(
  viewer: PdfViewer,
  signal: AbortSignal,
  perform: (action: () => Promise<unknown>) => void,
  error: (message: string) => void,
): void {
  bindClipboard(
    viewer.viewport,
    signal,
    (cut) =>
      perform(async () => {
        if (cut) throw new Error("PDF body text is read-only");
        await viewer.copy();
      }),
    () => error("PDF body text is read-only"),
    (failure) => error(failure.message),
    () => false,
  );
  viewer.viewport.addEventListener(
    "keydown",
    (event) => {
      if (
        event.defaultPrevented ||
        event.isComposing ||
        viewer.getSnapshot().paused
      )
        return;
      if (event.key === "PageDown" || event.key === "PageUp") {
        event.preventDefault();
        perform(() => viewer.navigatePage(event.key === "PageDown" ? 1 : -1));
      } else if (event.key === "F3") {
        event.preventDefault();
        perform(() => viewer.nextMatch(event.shiftKey ? -1 : 1));
      } else if (
        (event.ctrlKey || event.metaKey) &&
        event.key.toLowerCase() === "a" &&
        viewer.displayedPage
      ) {
        event.preventDefault();
        perform(() =>
          viewer.selectText(0, viewer.displayedPage?.text.length ?? 0),
        );
      }
    },
    { signal },
  );
}

export async function readPdfSelection(
  view: PdfView,
  range: boolean,
): Promise<string> {
  if (range) {
    const selection = await view.client.execute({
      operation: "selectedPdfRange",
      revision: view.state.revision,
      profile: view.profile,
    });
    return selection.text;
  }
  if (!view.layout) throw new Error("PDF page is not displayed");
  const { text } = await view.client.execute({
    operation: "selectedPdfText",
    layoutId: view.layout.id,
  });
  return text;
}

export function readPdfNavigation(view: PdfView, page?: string) {
  const target = page === undefined ? {} : { page };
  return view.enqueue(
    () => view.client.execute({ operation: "pdfNavigation", ...target }),
    false,
    true,
  );
}
