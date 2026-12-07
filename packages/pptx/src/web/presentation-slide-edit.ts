import type { PptxQuery, PptxSlideEdit } from "../core/pptx.js";
import type { PresentationNotes } from "./presentation-notes.js";
import type { PptxClient } from "./pptx.js";

export function createPresentationSlideEdits(
  client: PptxClient,
  profile: Record<string, string>,
  notes: PresentationNotes,
  host: {
    state(): PptxQuery;
    changed(state: PptxQuery): Promise<void>;
    enqueue<T>(operation: () => Promise<T>): Promise<T>;
  },
) {
  return {
    editSlides(change: PptxSlideEdit, slide?: string, revision?: number) {
      const current = slide === host.state().slide ? slide : undefined;
      return host.enqueue(async () =>
        host.changed(
          await client.execute({
            operation: "editPptxSlides",
            revision: await notes.flushRevision(
              revision,
              change.action,
              current,
            ),
            slide: slide ?? host.state().slide,
            change,
            profile,
          }),
        ),
      );
    },
    inspectSlides(bytes: Uint8Array) {
      const input = new Uint8Array(bytes);
      return host.enqueue(() =>
        client.execute({
          operation: "inspectPptxSlides",
          revision: host.state().revision,
          bytes: input,
          indices: [],
        }),
      );
    },
    importSlides(bytes: Uint8Array, indices: number[]) {
      const input = new Uint8Array(bytes);
      const selected = [...indices];
      const { revision, slide: after } = host.state();
      return host.enqueue(async () =>
        host.changed(
          await client.execute({
            operation: "importPptxSlides",
            revision: await notes.flushRevision(revision),
            bytes: input,
            indices: selected,
            after,
            profile,
          }),
        ),
      );
    },
  };
}
