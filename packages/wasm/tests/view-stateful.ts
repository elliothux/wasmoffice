import { expect } from "bun:test";
import { createArtifactSession, unwrapEnvelope } from "../src/index.js";
import {
  expectWasmError,
  loadWasm,
  makeDocxFixture,
  makePdfFixture,
  makePptxFixture,
  makeXlsxFixture,
} from "./fixtures.js";

export async function runViewStatefulChecks(): Promise<void> {
  const viewport = {
    scrollX: 0,
    scrollY: 0,
    width: 640,
    height: 480,
    zoom: 1,
    prefetchMargin: 0,
  };
  const callJson = (
    b: Awaited<ReturnType<typeof createArtifactSession>>,
    req: Record<string, unknown>,
    bytes?: Uint8Array,
  ): unknown =>
    unwrapEnvelope(
      b.call(
        JSON.stringify(req),
        bytes ? b.packInputs([bytes]) : b.exports.abi_new_inputs(),
      ),
    );
  const verifyUndoRedo = (
    b: Awaited<ReturnType<typeof createArtifactSession>>,
  ): void => {
    expect(
      (callJson(b, { command: "undo" }) as { changed: boolean }).changed,
    ).toBe(true);
    expect(
      (callJson(b, { command: "redo" }) as { changed: boolean }).changed,
    ).toBe(true);
  };

  // 1. view-docx: overlay-only fast path + hit_test + replace_text + undo + redo
  {
    const b = await createArtifactSession(
      "view-docx",
      loadWasm("view-docx.wasm"),
    );
    const openVal = callJson(
      b,
      { command: "open", bytesSlot: 0 },
      makeDocxFixture(),
    ) as { docVersion: string; paragraphIds: string[] };
    const pid = openVal.paragraphIds[0] ?? "1";
    const p1 = callJson(b, { command: "project", viewport }) as {
      outputSlot: number;
      docVersion: string;
      isDelta: boolean;
    };
    b.takeOutput(p1.outputSlot);
    expect(p1.isDelta).toBe(false);

    const pOverlay = callJson(b, {
      command: "project",
      viewport,
      overlays: [{ kind: "caret", x: 12, y: 12, w: 2, h: 16 }],
    }) as {
      outputSlot: number;
      visitedPages: number;
      builtContentNodes: number;
      overlayOnly: boolean;
      isDelta: boolean;
    };
    b.takeOutput(pOverlay.outputSlot);
    expect(pOverlay.overlayOnly).toBe(true);
    expect(pOverlay.visitedPages).toBe(0);
    expect(pOverlay.builtContentNodes).toBe(0);
    expect(pOverlay.isDelta).toBe(true);

    expect(
      (callJson(b, { command: "hit_test", x: 80, y: 80 }) as { hit: boolean })
        .hit,
    ).toBe(true);
    const edited = callJson(b, {
      command: "replace_text",
      paragraphId: pid,
      startUtf16: 0,
      endUtf16: 5,
      text: "Hi",
    }) as { text: string; canUndo: boolean };
    expect(edited.text).toBe("Hi Wasm");
    expect(edited.canUndo).toBe(true);

    const pDelta = callJson(b, { command: "project", viewport }) as {
      outputSlot: number;
      docVersion: string;
      isDelta: boolean;
    };
    b.takeOutput(pDelta.outputSlot);
    expect(pDelta.isDelta).toBe(true);
    expect(pDelta.docVersion).not.toBe(p1.docVersion);
    verifyUndoRedo(b);
    b.close();
  }

  // 2. view-xlsx: hit_test + set_cell_string + incremental delta + undo + redo
  {
    const b = await createArtifactSession(
      "view-xlsx",
      loadWasm("view-xlsx.wasm"),
    );
    callJson(b, { command: "open", bytesSlot: 0 }, makeXlsxFixture());
    const p1 = callJson(b, {
      command: "project",
      sheetName: "Sheet1",
      viewport,
    }) as { outputSlot: number; docVersion: string };
    b.takeOutput(p1.outputSlot);
    const hit = callJson(b, {
      command: "hit_test",
      sheetName: "Sheet1",
      x: 10,
      y: 10,
    }) as { hit: boolean; coord: string };
    expect(hit.hit).toBe(true);
    expect(hit.coord).toBe("A1");
    callJson(b, {
      command: "set_cell_string",
      sheetName: "Sheet1",
      coord: "A1",
      value: "Delta",
    });
    const p2 = callJson(b, {
      command: "project",
      sheetName: "Sheet1",
      viewport,
    }) as { outputSlot: number; docVersion: string; isDelta: boolean };
    b.takeOutput(p2.outputSlot);
    expect(p2.isDelta).toBe(true);
    expect(p2.docVersion).not.toBe(p1.docVersion);
    verifyUndoRedo(b);
    b.close();
  }

  // 3. view-pptx: hit_test + set_shape_text + incremental delta + undo + redo
  {
    const b = await createArtifactSession(
      "view-pptx",
      loadWasm("view-pptx.wasm"),
    );
    const openVal = callJson(
      b,
      { command: "open", bytesSlot: 0 },
      makePptxFixture(),
    ) as { slideIds: string[] };
    const p1 = callJson(b, {
      command: "project",
      slideIndex: 0,
      viewport,
    }) as { outputSlot: number; docVersion: string };
    b.takeOutput(p1.outputSlot);
    const hit = callJson(b, {
      command: "hit_test",
      slideIndex: 0,
      x: 10,
      y: 10,
    }) as { hit: boolean; shapeId: number };
    expect(hit.hit).toBe(true);
    expect(hit.shapeId).toBe(2);
    callJson(b, {
      command: "set_shape_text",
      slideId: openVal.slideIds[0] ?? "1",
      shapeId: 2,
      paragraphs: ["Live Slide"],
    });
    const p2 = callJson(b, {
      command: "project",
      slideIndex: 0,
      viewport,
    }) as { outputSlot: number; docVersion: string; isDelta: boolean };
    b.takeOutput(p2.outputSlot);
    expect(p2.isDelta).toBe(true);
    expect(p2.docVersion).not.toBe(p1.docVersion);
    verifyUndoRedo(b);
    b.close();
  }

  // 4. view-pdf: hit_test + rotate_page + incremental delta + undo + redo + ClosedSession parity
  {
    const b = await createArtifactSession(
      "view-pdf",
      loadWasm("view-pdf.wasm"),
    );
    callJson(b, { command: "open", bytesSlot: 0 }, makePdfFixture());
    const p1 = callJson(b, {
      command: "project",
      pageIndex: 0,
      viewport,
    }) as { outputSlot: number; docVersion: string; rotation: number };
    b.takeOutput(p1.outputSlot);
    expect(p1.rotation).toBe(0);
    const hit = callJson(b, {
      command: "hit_test",
      pageIndex: 0,
      x: 100,
      y: 100,
    }) as { hit: boolean; pageId: string };
    expect(hit.hit).toBe(true);
    callJson(b, {
      command: "rotate_page",
      pageId: hit.pageId,
      degrees: 90,
    });
    const p2 = callJson(b, {
      command: "project",
      pageIndex: 0,
      viewport,
    }) as {
      outputSlot: number;
      docVersion: string;
      pageWidth: number;
      pageHeight: number;
      rotation: number;
      isDelta: boolean;
    };
    b.takeOutput(p2.outputSlot);
    expect(p2.rotation).toBe(90);
    expect(p2.pageWidth).toBe(792);
    expect(p2.pageHeight).toBe(612);
    expect(p2.docVersion).not.toBe(p1.docVersion);
    const p3 = callJson(b, {
      command: "project",
      pageIndex: 0,
      viewport: { ...viewport, zoom: 1.5 },
    }) as { outputSlot: number; rotation: number; isDelta: boolean };
    b.takeOutput(p3.outputSlot);
    expect(p3.isDelta).toBe(true);
    expect(p3.rotation).toBe(90);
    verifyUndoRedo(b);
    callJson(b, { command: "close" });
    expectWasmError(
      () => callJson(b, { command: "project", pageIndex: 0, viewport }),
      "ClosedSession",
    );
    b.close();
  }
}
