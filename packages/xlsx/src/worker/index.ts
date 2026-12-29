import {
  backgroundCheckpoint,
  runCompositeDispatchFrame,
  serveDocument,
} from "@wasmoffice/web-core/worker";
import { isFontPendingResult } from "@wasmoffice/wasm/abi/session";
import type { OfficeCommand } from "@wasmoffice/web-core/protocol";
import type { XlsxCommand } from "../core/xlsx-command.js";
import { instantiateXlsx } from "../core/engine.js";
import type { XlsxFrameRequest } from "../core/xlsx-frame.js";
import type { XlsxQuery } from "../core/xlsx.js";
import type { CompactXlsxViewport } from "../core/xlsx-grid.js";
import type { XlsxMediaRequest } from "../core/xlsx-media.js";
import { hydrateXlsxBitmapGlyphs, prepareXlsxMedia } from "./media.js";
import { closeSurfaceBitmaps } from "@wasmoffice/web-core/image";
import { readDocumentRanges } from "@wasmoffice/wasm/range-session";
import {
  clearOpenedXlsx,
  openedXlsx,
  openXlsxFile,
  saveXlsxBytes,
  saveXlsxToPort,
  xlsxRangeStats,
  type XlsxFileCommand,
} from "./file.js";

serveDocument(
  instantiateXlsx,
  async (
    session,
    command:
      | OfficeCommand<XlsxCommand | XlsxFileCommand>
      | XlsxFrameRequest
      | XlsxMediaRequest,
    signal,
  ) => {
    if (command.operation === "budget") return session.defaultBudget();
    if (command.operation === "fileBudgetXlsx") return session.fileBudget();
    if (command.operation === "rangeStatsXlsx") return xlsxRangeStats(session);
    if (command.operation === "openXlsxFile") {
      return openXlsxFile(
        session,
        command.file,
        command.budget,
        command.date,
        command.row,
        signal,
      );
    }
    if (command.operation === "saveXlsxStream") {
      return saveXlsxToPort(session, command.revision, command.port, signal);
    }
    if (command.operation === "saveXlsx") {
      const open = openedXlsx(session);
      const supply = (bytes: Uint8Array) => session.supplyRange(bytes);
      const queryRevision = () =>
        session.executeWire({ operation: "queryXlsx" }) as { revision: number };
      const { revision } = open
        ? await readDocumentRanges(open.source, queryRevision, supply, signal)
        : queryRevision();
      return saveXlsxBytes(session, revision, signal);
    }
    if (
      command.operation === "openXlsx" ||
      command.operation === "createXlsx" ||
      command.operation === "importXlsxDelimited"
    ) {
      const result = session.executeWire(command);
      clearOpenedXlsx(session);
      return result;
    }
    const supply = (bytes: Uint8Array) => session.supplyRange(bytes);
    const execute = <C extends XlsxCommand>(next: C) => {
      const open = openedXlsx(session);
      const run = () => session.execute(next);
      return open
        ? readDocumentRanges(open.source, run, supply, signal)
        : run();
    };
    const executeWire = <C extends XlsxCommand>(next: C) => {
      const open = openedXlsx(session);
      const run = () => session.executeWire(next);
      return open
        ? readDocumentRanges(open.source, run, supply, signal)
        : run();
    };
    if (
      command.operation === "prepareXlsxPictures" ||
      command.operation === "prepareXlsxUpload"
    )
      return prepareXlsxMedia(session, command, signal);
    if (command.operation === "goalSeekXlsx")
      return session.runGoalSeek(command, () => backgroundCheckpoint(signal));
    if (command.operation !== "dispatchFrame") return executeWire(command);
    return runCompositeDispatchFrame(
      () => Promise.resolve(execute(command.command)),
      (opId) => {
        const open = openedXlsx(session);
        const run = () => session.resumeFontOperation(opId);
        return open
          ? readDocumentRanges(open.source, run, supply, signal)
          : Promise.resolve(run());
      },
      async (committed: XlsxQuery) => {
        let state = committed;
        if (command.present.movement) {
          const moved = await execute({
            operation: "navigateXlsx",
            revision: committed.revision,
            ...command.present.movement,
          });
          if (isFontPendingResult(moved)) return moved;
          state = moved;
        }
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
          const rawLayout = await executeWire(viewport);
          if (isFontPendingResult(rawLayout)) {
            closeSurfaceBitmaps(pictures.bitmaps);
            return rawLayout;
          }
          const layout = rawLayout as CompactXlsxViewport;
          await hydrateXlsxBitmapGlyphs(
            session,
            state.revision,
            layout.images,
            command.present.knownPictures,
            pictures,
            signal,
          );
          const selection = await execute({
            operation: "selectionXlsx",
            layoutId: layout.id,
          });
          if (isFontPendingResult(selection)) {
            closeSurfaceBitmaps(pictures.bitmaps);
            return selection;
          }
          return {
            state,
            scene: { layout, selection, ...pictures },
          };
        } catch (error) {
          closeSurfaceBitmaps(pictures.bitmaps);
          throw error;
        }
      },
      (opId) => session.cancelFontOperation(opId),
      (_orig, wrapped) => wrapped,
    );
  },
);
