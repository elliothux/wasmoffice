import { describe, expect, test } from "bun:test";
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";
import { openDocx } from "../../docx/src/index.js";
import { openPdf } from "../../pdf/src/index.js";
import { openPptx } from "../../pptx/src/index.js";
import { openXlsx } from "../../xlsx/src/index.js";
import {
  ABI_VERSION,
  ARTIFACT_IDS,
  STAGING_BYTES,
  WasmOfficeError,
  createArtifactSession,
  downloadBytesChunked,
  instantiateWasmArtifact,
  unwrapEnvelope,
  uploadBytesChunked,
} from "../src/index.js";
import {
  DIST_DIR,
  REPO_ROOT,
  dec,
  enc,
  expectWasmError,
  loadWasm,
  makeDocxFixture,
  makePdfFixture,
  makePptxFixture,
  makeXlsxFixture,
} from "./fixtures.js";
import { runViewStatefulChecks } from "./view-stateful.js";

describe("P58.7A WasmGC artifacts & headless pure-memory SDKs", () => {
  test("all 13 artifacts exist in manifest, enforce 1-page memory limit, and match ABI version", async () => {
    const manifestRaw = JSON.parse(
      fs.readFileSync(path.join(DIST_DIR, "manifest.json"), "utf-8"),
    ) as {
      abiVersion: number;
      stagingBytes: number;
      artifacts: Array<{ id: string; file: string; bytes: number }>;
    };
    expect(manifestRaw.abiVersion).toBe(ABI_VERSION);
    expect(manifestRaw.stagingBytes).toBe(STAGING_BYTES);
    expect(manifestRaw.artifacts.map((a) => a.id)).toEqual([...ARTIFACT_IDS]);

    for (const entry of manifestRaw.artifacts) {
      const bytes = loadWasm(entry.file);
      expect(bytes.byteLength).toBe(entry.bytes);
      const inst = await instantiateWasmArtifact(
        entry.id as (typeof ARTIFACT_IDS)[number],
        bytes,
      );
      expect(inst.exports.abi_version()).toBe(ABI_VERSION);
      expect(inst.exports.abi_memory.buffer.byteLength).toBe(STAGING_BYTES);
    }
  });

  test("DOCX open/edit/undo/redo/permission/cancel/version-mismatch/save/reopen/close", async () => {
    const wasm = loadWasm("docx.wasm");
    const fixture = makeDocxFixture();
    const session = await openDocx(fixture, {
      wasm,
      sourceId: "docx-mem",
      sourceVersion: 7,
    });
    expect(session.paragraphCount()).toBe(2);
    const ids = session.paragraphIds();
    expect(ids.length).toBe(2);
    const p0 = ids[0];
    if (p0 === undefined) throw new Error("missing p0");
    expect(session.paragraphText(p0)).toBe("Hello Wasm");

    const edited = session.replaceParagraphText(p0, "Updated DOCX");
    expect(edited.isDirty).toBe(true);
    expect(edited.canUndo).toBe(true);
    expect(session.paragraphText(p0)).toBe("Updated DOCX");

    expect(session.undo().changed).toBe(true);
    expect(session.paragraphText(p0)).toBe("Hello Wasm");
    expect(session.redo().changed).toBe(true);
    expect(session.paragraphText(p0)).toBe("Updated DOCX");

    expectWasmError(
      () =>
        session.replaceParagraphText(p0, "Denied", { permissions: ["Read"] }),
      "PermissionDenied",
    );
    const aborted = new AbortController();
    aborted.abort("stop-docx");
    expectWasmError(
      () => session.save({ signal: aborted.signal }),
      "Cancelled",
    );
    expectWasmError(
      () => session.save({ expectedSourceVersion: 99 }),
      "VersionMismatch",
    );

    const saved = session.save({ expectedSourceVersion: 7 });
    expect(saved.bytes.byteLength).toBeGreaterThan(0);
    session.close();
    expectWasmError(() => session.paragraphCount(), "ClosedSession");

    const reopened = await openDocx(saved.bytes, { wasm });
    const rids = reopened.paragraphIds();
    expect(reopened.paragraphText(rids[0] ?? "1")).toBe("Updated DOCX");
    reopened.close();
  });

  test("XLSX open/edit/formula/recalculate/undo/redo/permission/cancel/save/reopen", async () => {
    const wasm = loadWasm("xlsx.wasm");
    const fixture = makeXlsxFixture();
    const session = await openXlsx(fixture, {
      wasm,
      sourceId: "xlsx-mem",
      sourceVersion: 5,
      calcMode: "automatic",
    });
    expect(session.sheetCount()).toBe(1);
    expect(session.sheetNames()).toEqual(["Sheet1"]);
    expect(session.getCell("Sheet1", "B1").value).toEqual({
      kind: "number",
      value: 10,
    });

    session.setCellNumber("Sheet1", "B1", 40);
    session.setCellString("Sheet1", "A1", "Total");
    session.setCellFormula("Sheet1", "D1", "B1+C1");
    session.recalculate();
    expect(session.getCell("Sheet1", "A1").value).toEqual({
      kind: "string",
      value: "Total",
    });
    expect(session.getCell("Sheet1", "D1").value).toEqual({
      kind: "number",
      value: 60,
    });

    expect(session.undo().changed).toBe(true);
    expect(session.redo().changed).toBe(true);
    session.recalculate();
    expect(session.getCell("Sheet1", "D1").value).toEqual({
      kind: "number",
      value: 60,
    });

    expectWasmError(
      () =>
        session.setCellNumber("Sheet1", "B1", 99, { permissions: ["Read"] }),
      "PermissionDenied",
    );
    const aborted = new AbortController();
    aborted.abort("stop-xlsx");
    expectWasmError(
      () => session.save({ signal: aborted.signal }),
      "Cancelled",
    );
    expectWasmError(
      () => session.save({ expectedSourceVersion: 999 }),
      "VersionMismatch",
    );

    const saved = session.save({ expectedSourceVersion: 5 });
    session.close();

    const reopened = await openXlsx(saved.bytes, {
      wasm,
      calcMode: "automatic",
    });
    expect(reopened.getCell("Sheet1", "A1").value).toEqual({
      kind: "string",
      value: "Total",
    });
    expect(reopened.getCell("Sheet1", "B1").value).toEqual({
      kind: "number",
      value: 40,
    });
    expect(reopened.getCell("Sheet1", "D1").value).toEqual({
      kind: "number",
      value: 60,
    });
    reopened.close();
  });

  test("PPTX open/edit/theme/delete/undo/redo/permission/cancel/save/reopen", async () => {
    const wasm = loadWasm("pptx.wasm");
    const fixture = makePptxFixture();
    const session = await openPptx(fixture, {
      wasm,
      sourceId: "pptx-mem",
      sourceVersion: 3,
    });
    expect(session.slideCount()).toBe(1);
    const slide = session.slideShapes(0);
    expect(slide.slideId).not.toBeNull();
    const slideId = slide.slideId ?? "1";
    expect(slide.shapes.length).toBe(2);

    session.setShapeText(slideId, 2, ["Updated Slide Title"]);
    session.setThemeColor("accent1", 10, 20, 30);
    session.deleteShape(slideId, 3);
    expect(session.slideShapes(0).shapes.length).toBe(1);

    expect(session.undo().changed).toBe(true);
    expect(session.slideShapes(0).shapes.length).toBe(2);
    expect(session.redo().changed).toBe(true);
    expect(session.slideShapes(0).shapes.length).toBe(1);

    expectWasmError(
      () =>
        session.setShapeText(slideId, 2, ["Nope"], { permissions: ["Read"] }),
      "PermissionDenied",
    );
    const aborted = new AbortController();
    aborted.abort("stop-pptx");
    expectWasmError(
      () => session.save({ signal: aborted.signal }),
      "Cancelled",
    );
    expectWasmError(
      () => session.save({ expectedSourceVersion: 42 }),
      "VersionMismatch",
    );

    const saved = session.save({ expectedSourceVersion: 3 });
    session.close();

    const reopened = await openPptx(saved.bytes, { wasm });
    const rs = reopened.slideShapes(0);
    expect(rs.shapes.length).toBe(1);
    expect(rs.shapes[0]?.paragraphs).toEqual(["Updated Slide Title"]);
    reopened.close();
  });

  test("PDF open/rotate/undo/redo/permission/cancel/incremental save/suffix/reopen", async () => {
    const wasm = loadWasm("pdf.wasm");
    const fixture = makePdfFixture();
    const session = await openPdf(fixture, {
      wasm,
      sourceId: "pdf-mem",
      sourceVersion: 9,
    });
    expect(session.pageCount()).toBe(1);
    expect(session.securityInfo().isEncrypted).toBe(false);
    const meta0 = session.pageMeta(0);
    expect(meta0.effectiveRotate).toBe(0);

    session.rotatePage(meta0.pageId, 90);
    expect(session.pageMeta(0).effectiveRotate).toBe(90);
    session.rotatePageBy(meta0.pageId, 90);
    expect(session.pageMeta(0).effectiveRotate).toBe(180);

    expect(session.undo().changed).toBe(true);
    expect(session.pageMeta(0).effectiveRotate).toBe(90);
    expect(session.redo().changed).toBe(true);
    expect(session.pageMeta(0).effectiveRotate).toBe(180);

    expectWasmError(
      () => session.rotatePage(meta0.pageId, 270, { permissions: ["Read"] }),
      "PermissionDenied",
    );
    const aborted = new AbortController();
    aborted.abort("stop-pdf");
    expectWasmError(
      () => session.save({ signal: aborted.signal }),
      "Cancelled",
    );
    expectWasmError(
      () => session.save({ expectedSourceVersion: 100 }),
      "VersionMismatch",
    );

    const full = session.save({ expectedSourceVersion: 9 });
    const suffix = session.save({ expectedSourceVersion: 9, suffixOnly: true });
    expect(full.bytes.subarray(0, fixture.byteLength)).toEqual(fixture);
    expect(full.bytes.subarray(fixture.byteLength)).toEqual(suffix.bytes);
    expect(dec.decode(full.bytes.subarray(0, 5))).toBe("%PDF-");
    session.close();

    const reopened = await openPdf(full.bytes, { wasm });
    expect(reopened.pageMeta(0).effectiveRotate).toBe(180);
    reopened.close();
  });

  test("chunked >64 KiB upload/download roundtrip and mid-transfer cancellation", async () => {
    const basePdf = makePdfFixture();
    // Embed a >200 KiB deterministic comment inside the PDF so both upload and download span 4+ chunks.
    const padLen = STAGING_BYTES * 3 + 1234;
    const padHeader = enc.encode("%PAD:");
    const pad = new Uint8Array(padHeader.length + padLen + 1);
    pad.set(padHeader, 0);
    for (let i = 0; i < padLen; i += 1) {
      pad[padHeader.length + i] = 0x41 + (i % 26);
    }
    pad[pad.length - 1] = 0x0a;
    const bigPdf = new Uint8Array(pad.length + basePdf.length);
    bigPdf.set(basePdf.subarray(0, 9), 0); // "%PDF-1.4\n"
    // Rebuild classic PDF with large comment inside object 3 so offsets stay valid.
    const obj1 = "<< /Type /Catalog /Pages 2 0 R >>";
    const obj2 =
      "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 612 792] >>";
    const obj3 = `<< /Type /Page /Parent 2 0 R >> % ${dec.decode(pad.subarray(padHeader.length, pad.length - 1))}`;
    const builtObjects = [obj1, obj2, obj3];
    let text = "%PDF-1.4\n";
    const offsets: number[] = [];
    for (let i = 0; i < builtObjects.length; i += 1) {
      offsets.push(text.length);
      text += `${i + 1} 0 obj\n${builtObjects[i]}\nendobj\n`;
    }
    const xrefOff = text.length;
    text += `xref\n0 ${builtObjects.length + 1}\n0000000000 65535 f \n`;
    for (const off of offsets) {
      text += `${String(off).padStart(10, "0")} 00000 n \n`;
    }
    text += `trailer\n<< /Size ${builtObjects.length + 1} /Root 1 0 R >>\nstartxref\n${xrefOff}\n%%EOF\n`;
    const largePdf = enc.encode(text);
    expect(largePdf.byteLength).toBeGreaterThan(STAGING_BYTES * 3);

    const session = await openPdf(largePdf, { wasm: loadWasm("pdf.wasm") });
    const p0 = session.pageMeta(0);
    session.rotatePage(p0.pageId, 90);
    const saved = session.save();
    expect(saved.bytes.byteLength).toBeGreaterThan(largePdf.byteLength);
    expect(saved.bytes.subarray(0, largePdf.byteLength)).toEqual(largePdf);
    session.close();

    // Verify mid-upload and mid-download abort release buffers cleanly and never grow linear memory.
    const inst = await instantiateWasmArtifact("pdf", loadWasm("pdf.wasm"));
    let uploadChecks = 0;
    const midUploadAbort = {
      get aborted() {
        uploadChecks += 1;
        return uploadChecks >= 3;
      },
      reason: "aborted-mid-upload",
      addEventListener() {},
      removeEventListener() {},
    };
    expectWasmError(
      () => uploadBytesChunked(inst.exports, largePdf, midUploadAbort),
      "Cancelled",
    );
    expect(inst.exports.abi_memory.buffer.byteLength).toBe(STAGING_BYTES);

    const handle = (inst.rawExports["pdf_new"] as () => number)();
    const callFn = inst.rawExports["pdf_call"] as (
      h: number,
      q: string,
      i: unknown,
    ) => string;
    const inputs = inst.exports.abi_new_inputs();
    const staged = uploadBytesChunked(inst.exports, largePdf);
    inst.exports.abi_push_bytes(inputs, staged);
    unwrapEnvelope(
      callFn(handle, JSON.stringify({ command: "open", bytesSlot: 0 }), inputs),
    );
    const saveMeta = unwrapEnvelope(
      callFn(
        handle,
        JSON.stringify({ command: "save" }),
        inst.exports.abi_new_inputs(),
      ),
    ) as { outputSlot: number };

    let downloadChecks = 0;
    const midDownloadAbort = {
      get aborted() {
        downloadChecks += 1;
        return downloadChecks >= 3;
      },
      reason: "aborted-mid-download",
      addEventListener() {},
      removeEventListener() {},
    };
    expectWasmError(
      () =>
        downloadBytesChunked(
          inst.exports,
          handle,
          saveMeta.outputSlot,
          midDownloadAbort,
        ),
      "Cancelled",
    );
    // Slot must already be cleared after abort.
    expect(
      downloadBytesChunked(inst.exports, handle, saveMeta.outputSlot)
        .byteLength,
    ).toBe(0);
    expect(inst.exports.abi_memory.buffer.byteLength).toBe(STAGING_BYTES);
    (inst.rawExports["pdf_close"] as (h: number) => void)(handle);

    // Smoke-test embedded-pptx artifact open/opens/close as well.
    const emb = await createArtifactSession(
      "embedded-pptx",
      loadWasm("embedded-pptx.wasm"),
    );
    unwrapEnvelope(
      emb.call(
        JSON.stringify({ command: "open", bytesSlot: 0 }),
        emb.packInputs([makePptxFixture()]),
      ),
    );
    const opens = unwrapEnvelope(
      emb.call(
        JSON.stringify({ command: "embedded_workbook_opens" }),
        emb.exports.abi_new_inputs(),
      ),
    ) as { count: number };
    expect(opens.count).toBe(0);
    emb.close();
  });

  test("view-* foreign libraries emit valid WOSC v2 bytes (magic 0x43534F57)", async () => {
    const viewCases = [
      {
        id: "view-docx" as const,
        file: "view-docx.wasm",
        bytes: makeDocxFixture(),
        extra: {},
      },
      {
        id: "view-xlsx" as const,
        file: "view-xlsx.wasm",
        bytes: makeXlsxFixture(),
        extra: { sheetName: "Sheet1" },
      },
      {
        id: "view-pptx" as const,
        file: "view-pptx.wasm",
        bytes: makePptxFixture(),
        extra: { slideIndex: 0 },
      },
      {
        id: "view-pdf" as const,
        file: "view-pdf.wasm",
        bytes: makePdfFixture(),
        extra: { pageIndex: 0 },
      },
    ];
    for (const tc of viewCases) {
      const binding = await createArtifactSession(tc.id, loadWasm(tc.file));
      const inputs = binding.packInputs([tc.bytes]);
      unwrapEnvelope(
        binding.call(JSON.stringify({ command: "open", bytesSlot: 0 }), inputs),
      );
      const proj = unwrapEnvelope(
        binding.call(
          JSON.stringify({
            command: "project",
            ...tc.extra,
            viewport: {
              scrollX: 0,
              scrollY: 0,
              width: 640,
              height: 480,
              zoom: 1,
              prefetchMargin: 0,
            },
          }),
          binding.exports.abi_new_inputs(),
        ),
      ) as { outputSlot: number; byteLength: number };
      const wosc = binding.takeOutput(proj.outputSlot);
      expect(wosc.byteLength).toBe(proj.byteLength);
      expect(wosc.byteLength).toBeGreaterThanOrEqual(44);
      const magic = new DataView(wosc.buffer, wosc.byteOffset, 4).getUint32(
        0,
        true,
      );
      expect(magic).toBe(0x43534f57);
      binding.close();
    }
  });

  test("strict isolation: node:vm has no DOM/storage/network/Worker/Node globals and packages have clean dependency graphs", async () => {
    const ctx = vm.createContext({
      WebAssembly,
      Uint8Array,
      DataView,
      TextEncoder,
      TextDecoder,
      Promise,
      Reflect,
      JSON,
      Array,
      Object,
      Set,
      Map,
      Error,
      Number,
      String,
      RegExp,
      Math,
      wasmBytes: loadWasm("pdf.wasm"),
    });
    const ok = await vm.runInContext(
      `(async () => {
        const mod = await WebAssembly.compile(wasmBytes, { builtins: ["js-string"], importedStringConstants: "_" });
        const inst = await WebAssembly.instantiate(mod, {});
        return typeof window === "undefined"
          && typeof document === "undefined"
          && typeof fetch === "undefined"
          && typeof localStorage === "undefined"
          && typeof Worker === "undefined"
          && typeof process === "undefined"
          && inst.exports.abi_version() === 1
          && inst.exports.abi_memory.buffer.byteLength === 65536;
      })()`,
      ctx,
    );
    expect(ok).toBe(true);

    // Check moon.pkg isolation across both ffi-wasm and shared sdk/wire packages
    const pkgForbidden: Record<string, string[]> = {
      "modules/ffi-wasm/src/docx/moon.pkg": [
        "spreadsheet",
        "presentation",
        "pdf",
        "fonts",
        "layout",
        "view",
      ],
      "modules/ffi-wasm/src/xlsx/moon.pkg": [
        "document",
        "presentation",
        "pdf",
        "fonts",
        "layout",
        "view",
      ],
      "modules/ffi-wasm/src/pptx/moon.pkg": [
        "spreadsheet",
        "document",
        "pdf",
        "fonts",
        "layout",
        "view",
      ],
      "modules/ffi-wasm/src/pdf/moon.pkg": [
        "ooxml",
        "document",
        "spreadsheet",
        "presentation",
        "fonts",
        "layout",
        "view",
      ],
      "modules/sdk/src/wire/docx/moon.pkg": [
        "spreadsheet",
        "presentation",
        "pdf",
        "fonts",
        "layout",
        "view",
      ],
      "modules/sdk/src/wire/xlsx/moon.pkg": [
        "document",
        "presentation",
        "pdf",
        "fonts",
        "layout",
        "view",
      ],
      "modules/sdk/src/wire/pptx/moon.pkg": [
        "spreadsheet",
        "document",
        "pdf",
        "fonts",
        "layout",
        "view",
      ],
      "modules/sdk/src/wire/pdf/moon.pkg": [
        "ooxml",
        "document",
        "spreadsheet",
        "presentation",
        "fonts",
        "layout",
        "view",
      ],
    };
    for (const [rel, forbidden] of Object.entries(pkgForbidden)) {
      const content = fs.readFileSync(path.join(REPO_ROOT, rel), "utf-8");
      for (const word of forbidden) {
        expect(content.includes(`/${word}`)).toBe(false);
      }
    }

    // Check headless TS package.json & source hygiene
    const hostForbidden = [
      "localStorage",
      "indexedDB",
      "fetch(",
      "new Worker",
      "document.",
      "window.",
      "navigator.",
      "node:",
    ];
    for (const pkg of ["docx", "xlsx", "pptx", "pdf"]) {
      const pkgJson = JSON.parse(
        fs.readFileSync(
          path.join(REPO_ROOT, `packages/${pkg}/package.json`),
          "utf-8",
        ),
      ) as { dependencies: Record<string, string> };
      expect(Object.keys(pkgJson.dependencies)).toEqual(["@wasmoffice/wasm"]);
      const src = fs.readFileSync(
        path.join(REPO_ROOT, `packages/${pkg}/src/index.ts`),
        "utf-8",
      );
      for (const token of hostForbidden) {
        expect(src.includes(token)).toBe(false);
      }
    }
    for (const file of fs.readdirSync(
      path.join(REPO_ROOT, "packages/wasm/src"),
    )) {
      if (!file.endsWith(".ts")) continue;
      const src = fs.readFileSync(
        path.join(REPO_ROOT, "packages/wasm/src", file),
        "utf-8",
      );
      for (const token of hostForbidden) {
        expect(src.includes(token)).toBe(false);
      }
    }
  });

  test("70 consecutive stateless saves and full G02 save-receipt lifecycle across all 4 formats", async () => {
    const runners = [
      {
        name: "docx",
        open: async () => {
          const s = await openDocx(makeDocxFixture(), {
            wasm: loadWasm("docx.wasm"),
            sourceId: "g02-docx",
          });
          const p0 = s.paragraphIds()[0] ?? "1";
          return {
            session: s,
            edit: (label: string) => s.replaceParagraphText(p0, label),
          };
        },
      },
      {
        name: "xlsx",
        open: async () => {
          const s = await openXlsx(makeXlsxFixture(), {
            wasm: loadWasm("xlsx.wasm"),
            sourceId: "g02-xlsx",
          });
          return {
            session: s,
            edit: (label: string) => s.setCellString("Sheet1", "A1", label),
          };
        },
      },
      {
        name: "pptx",
        open: async () => {
          const s = await openPptx(makePptxFixture(), {
            wasm: loadWasm("pptx.wasm"),
            sourceId: "g02-pptx",
          });
          const sid = s.slideShapes(0).slideId ?? "1";
          return {
            session: s,
            edit: (label: string) => s.setShapeText(sid, 2, [label]),
          };
        },
      },
      {
        name: "pdf",
        open: async () => {
          const s = await openPdf(makePdfFixture(), {
            wasm: loadWasm("pdf.wasm"),
            sourceId: "g02-pdf",
          });
          const pid = s.pageMeta(0).pageId;
          let deg = 0;
          return {
            session: s,
            edit: (_label: string) => {
              deg = (deg + 90) % 360;
              return s.rotatePage(pid, deg);
            },
          };
        },
      },
    ];

    for (const r of runners) {
      const { session, edit } = await r.open();
      // 70 consecutive default copy saves must auto-settle and never hit 64 pending limit.
      edit("edit-0");
      for (let i = 0; i < 70; i += 1) {
        const res = session.save();
        expect(res.target).toBe("copy");
        expect(res.bytes.byteLength).toBeGreaterThan(0);
      }
      expect(session.saveStatus().pendingCount).toBe(0);
      expect(session.isDirty).toBe(true);

      // G02: begin V1, mutate V2, spoof/fail/cancel/incomplete, V1 confirms -> stillDirty,
      // then V2 confirms -> dirtyCleared, late replay -> ignored.
      const v1 = session.beginSave();
      expect(v1.target).toBe("primary");
      expect(session.saveStatus().pendingCount).toBe(1);

      // Spoofed receipt hash must be ignored and keep pendingCount == 1.
      const spoof = session.confirmSave({
        receiptId: v1.receiptId,
        outcome: "confirmed",
        contentHash: "deadbeef",
      });
      expect(spoof.status).toBe("ignored");
      expect(session.saveStatus().pendingCount).toBe(1);

      // Non-confirming outcomes leave document dirty and clear pending slot.
      expect(
        session.confirmSave({
          receiptId: v1.receiptId,
          outcome: "failed",
          reason: "disk full",
        }).status,
      ).toBe("stillDirty");
      expect(session.saveStatus().pendingCount).toBe(0);

      const v1b = session.beginSave();
      expect(
        session.confirmSave({
          receiptId: v1b.receiptId,
          outcome: "cancelled",
        }).status,
      ).toBe("stillDirty");
      const v1c = session.beginSave();
      expect(
        session.confirmSave({
          receiptId: v1c.receiptId,
          outcome: "stream_incomplete",
        }).status,
      ).toBe("stillDirty");

      // V1 in-flight while V2 edit lands.
      const sV1 = session.beginSave();
      edit("edit-v2");
      const v1Ack = session.confirmSave({
        receiptId: sV1.receiptId,
        outcome: "confirmed",
      });
      expect(v1Ack.status).toBe("stillDirty");
      expect(v1Ack.isDirty).toBe(true);
      expect(v1Ack.savedVersion).toBe(sV1.requestVersion);

      // Out-of-order: prepare seqA (V2), edit V3, prepare seqB (V3), confirm seqB first.
      const seqA = session.beginSave();
      edit("edit-v3");
      const seqB = session.beginSave();
      expect(session.saveStatus().pendingCount).toBe(2);
      const bAck = session.confirmSave({
        receiptId: seqB.receiptId,
        outcome: "confirmed",
      });
      expect(bAck.status).toBe("dirtyCleared");
      expect(bAck.isDirty).toBe(false);
      expect(session.savedVersion).toBe(seqB.requestVersion);

      // Superseded seqA and duplicate replay of seqB are ignored.
      expect(
        session.confirmSave({
          receiptId: seqA.receiptId,
          outcome: "confirmed",
        }).status,
      ).toBe("ignored");
      expect(
        session.confirmSave({
          receiptId: seqB.receiptId,
          outcome: "confirmed",
        }).status,
      ).toBe("ignored");

      // cancelSave clears pending slot cleanly.
      const cancelledReq = session.beginSave();
      expect(session.saveStatus().pendingCount).toBe(1);
      const cancelRes = session.cancelSave(cancelledReq.receiptId);
      expect(cancelRes.cancelled).toBe(true);
      expect(session.saveStatus().pendingCount).toBe(0);

      session.close();
    }
  });

  test("corrupt bytes map structurally to Corruption across all 4 formats", async () => {
    const garbage = new Uint8Array([0, 1, 2, 3, 4, 5]);
    const attempts = [
      () => openDocx(garbage, { wasm: loadWasm("docx.wasm") }),
      () => openXlsx(garbage, { wasm: loadWasm("xlsx.wasm") }),
      () => openPptx(garbage, { wasm: loadWasm("pptx.wasm") }),
      () => openPdf(garbage, { wasm: loadWasm("pdf.wasm") }),
    ];
    for (const attempt of attempts) {
      let caught: unknown;
      try {
        await attempt();
      } catch (err) {
        caught = err;
      }
      expect(caught).toBeInstanceOf(WasmOfficeError);
      if (caught instanceof WasmOfficeError) {
        expect(caught.code).toBe("Corruption");
      }
    }
  });

  test("view-docx caches PaginationOutput for overlay-only fast path and all view-* support stateful edit/undo/redo/hit_test", async () => {
    await runViewStatefulChecks();
  });
});
