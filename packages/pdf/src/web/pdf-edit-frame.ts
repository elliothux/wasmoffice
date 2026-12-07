import type { PdfClient } from "./pdf.js";
import type { PdfView } from "./pdf-view.js";
import type { EditCommand } from "./pdf-draft.js";

export function dispatchPdfEdit(
  client: PdfClient,
  view: PdfView,
  command: EditCommand,
) {
  return view.authoritative(async () => {
    if (
      command.operation === "setPdfFieldValue" ||
      command.operation === "movePdfObject"
    ) {
      const readingPages = view.readingView?.framePages(view.state);
      return client.dispatchFrame({
        operation: "dispatchFrame",
        command,
        present: {
          page: view.state.page,
          profile: view.profile,
          imageScale:
            (view.getSnapshot().zoom * 96 * window.devicePixelRatio) / 72,
          ...(readingPages === undefined ? {} : { readingPages }),
        },
      });
    }
    const state =
      command.operation === "insertPdfRaster" ||
      command.operation === "insertPdfRasterStamp"
        ? await client.editRaster(command)
        : await client.execute(command);
    return { state, presentation: undefined };
  });
}
