import {
  backgroundCheckpoint,
  serveDocument,
} from "@wasmoffice/web-core/worker";
import type { OfficeCommand } from "@wasmoffice/web-core/protocol";
import type { XlsxCommand } from "../core/xlsx-command.js";
import { instantiateXlsx } from "../core/engine.js";
import { completeFrame } from "@wasmoffice/web-core/frame";
import type { XlsxFrameRequest } from "../core/xlsx-frame.js";
import type { CompactXlsxViewport } from "../core/xlsx-grid.js";
import type { XlsxMediaRequest } from "../core/xlsx-media.js";
import { prepareXlsxMedia } from "./media.js";
import { closeSurfaceBitmaps } from "@wasmoffice/web-core/image";

serveDocument(
  instantiateXlsx,
  async (
    session,
    command: OfficeCommand<XlsxCommand> | XlsxFrameRequest | XlsxMediaRequest,
    signal,
  ) => {
    if (command.operation === "budget") return session.defaultBudget();
    if (
      command.operation === "prepareXlsxPictures" ||
      command.operation === "prepareXlsxUpload"
    )
      return prepareXlsxMedia(session, command, signal);
    if (command.operation === "goalSeekXlsx")
      return session.runGoalSeek(command, () => backgroundCheckpoint(signal));
    if (command.operation !== "dispatchFrame")
      return session.executeWire(command);
    const committed = session.execute(command.command);
    let state = committed;
    const presentation = await completeFrame(committed, async () => {
      if (command.present.movement)
        state = session.execute({
          operation: "navigateXlsx",
          revision: committed.revision,
          ...command.present.movement,
        });
      const viewport = {
        ...command.present.viewport,
        operation: "viewportXlsx",
        sheet: state.sheet,
      } as const;
      const pictures = state.hasDrawing
        ? await prepareXlsxMedia(
            session,
            {
              operation: "prepareXlsxPictures",
              revision: state.revision,
              sheets: [state.sheet],
              profile: viewport.profile,
              known: command.present.knownPictures,
              print: false,
              ...(viewport.screenScale === undefined
                ? {}
                : { imageScale: viewport.screenScale }),
            },
            signal,
          )
        : { identities: [], bitmaps: [] };
      try {
        const layout = session.executeWire(viewport) as CompactXlsxViewport;
        const selection = session.execute({
          operation: "selectionXlsx",
          layoutId: layout.id,
        });
        return { layout, selection, ...pictures };
      } catch (error) {
        closeSurfaceBitmaps(pictures.bitmaps);
        throw error;
      }
    });
    return { ...presentation, state };
  },
);
