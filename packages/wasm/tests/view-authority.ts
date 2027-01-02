import { expect } from "bun:test";
import fs from "node:fs";
import path from "node:path";
import { createArtifactSession, unwrapEnvelope } from "../src/index.js";
import {
  REPO_ROOT,
  enc,
  expectWasmError,
  loadWasm,
  makeDocxFixture,
  makePdfFixture,
  makePptxFixture,
  makeXlsxFixture,
  makeZip,
} from "./fixtures.js";

function callView(
  b: Awaited<ReturnType<typeof createArtifactSession>>,
  req: Record<string, unknown>,
  inputs?: Uint8Array[],
): Record<string, unknown> {
  return unwrapEnvelope(
    b.call(
      JSON.stringify(req),
      inputs && inputs.length > 0
        ? b.packInputs(inputs)
        : b.exports.abi_new_inputs(),
    ),
  ) as Record<string, unknown>;
}

export async function runViewAuthorityChecks(): Promise<void> {
  // 1. view-docx
  {
    const b = await createArtifactSession(
      "view-docx",
      loadWasm("view-docx.wasm"),
    );
    expectWasmError(
      () =>
        callView(b, { command: "open", bytesSlot: 0, permissions: [] }, [
          makeDocxFixture(),
        ]),
      "PermissionDenied",
    );
    const openRo = callView(
      b,
      { command: "open", bytesSlot: 0, permissions: ["Read"] },
      [makeDocxFixture()],
    );
    const pid = (openRo["paragraphIds"] as string[])[0] ?? "1";
    expectWasmError(
      () =>
        callView(b, {
          command: "replace_text",
          paragraphId: pid,
          startUtf16: 0,
          endUtf16: 1,
          text: "X",
        }),
      "PermissionDenied",
    );
    expectWasmError(
      () =>
        callView(b, {
          command: "replace_paragraph_text",
          paragraphId: pid,
          text: "Denied",
        }),
      "PermissionDenied",
    );
    const openRw = callView(b, { command: "open", bytesSlot: 0 }, [
      makeDocxFixture(),
    ]);
    const pidRw = (openRw["paragraphIds"] as string[])[0] ?? "1";
    expectWasmError(
      () =>
        callView(b, {
          command: "replace_text",
          paragraphId: pidRw,
          startUtf16: 0,
          endUtf16: 1,
          text: "X",
          permissions: ["Read"],
        }),
      "PermissionDenied",
    );
    expectWasmError(
      () =>
        callView(b, {
          command: "replace_paragraph_text",
          paragraphId: pidRw,
          text: "Denied",
          permissions: ["Read"],
        }),
      "PermissionDenied",
    );
    callView(b, {
      command: "replace_paragraph_text",
      paragraphId: pidRw,
      text: "Unified View Save",
    });
    const saved = callView(b, { command: "save" });
    expect(
      b.takeOutput(saved["outputSlot"] as number).byteLength,
    ).toBeGreaterThan(0);
    b.close();
  }

  // 2. view-xlsx
  {
    const b = await createArtifactSession(
      "view-xlsx",
      loadWasm("view-xlsx.wasm"),
    );
    expectWasmError(
      () =>
        callView(b, { command: "open", bytesSlot: 0, permissions: [] }, [
          makeXlsxFixture(),
        ]),
      "PermissionDenied",
    );
    callView(b, { command: "open", bytesSlot: 0, permissions: ["Read"] }, [
      makeXlsxFixture(),
    ]);
    expectWasmError(
      () =>
        callView(b, {
          command: "set_cell_string",
          sheetName: "Sheet1",
          coord: "A1",
          value: "Denied",
        }),
      "PermissionDenied",
    );
    expectWasmError(
      () =>
        callView(b, {
          command: "set_cell_number",
          sheetName: "Sheet1",
          coord: "B1",
          value: 99,
        }),
      "PermissionDenied",
    );
    callView(b, { command: "open", bytesSlot: 0 }, [makeXlsxFixture()]);
    expectWasmError(
      () =>
        callView(b, {
          command: "set_cell_string",
          sheetName: "Sheet1",
          coord: "A1",
          value: "Denied",
          permissions: ["Read"],
        }),
      "PermissionDenied",
    );
    const saved = callView(b, { command: "save" });
    expect(
      b.takeOutput(saved["outputSlot"] as number).byteLength,
    ).toBeGreaterThan(0);
    b.close();
  }

  // 3. view-pptx
  {
    const b = await createArtifactSession(
      "view-pptx",
      loadWasm("view-pptx.wasm"),
    );
    expectWasmError(
      () =>
        callView(b, { command: "open", bytesSlot: 0, permissions: [] }, [
          makePptxFixture(),
        ]),
      "PermissionDenied",
    );
    const openRo = callView(
      b,
      { command: "open", bytesSlot: 0, permissions: ["Read"] },
      [makePptxFixture()],
    );
    const sid = (openRo["slideIds"] as string[])[0] ?? "1";
    expectWasmError(
      () =>
        callView(b, {
          command: "set_shape_text",
          slideId: sid,
          shapeId: 2,
          paragraphs: ["Denied"],
        }),
      "PermissionDenied",
    );
    const openRw = callView(b, { command: "open", bytesSlot: 0 }, [
      makePptxFixture(),
    ]);
    const sidRw = (openRw["slideIds"] as string[])[0] ?? "1";
    expectWasmError(
      () =>
        callView(b, {
          command: "set_shape_text",
          slideId: sidRw,
          shapeId: 2,
          paragraphs: ["Denied"],
          permissions: ["Read"],
        }),
      "PermissionDenied",
    );
    const saved = callView(b, { command: "save" });
    expect(
      b.takeOutput(saved["outputSlot"] as number).byteLength,
    ).toBeGreaterThan(0);
    b.close();
  }

  // 4. view-pdf
  {
    const b = await createArtifactSession(
      "view-pdf",
      loadWasm("view-pdf.wasm"),
    );
    expectWasmError(
      () =>
        callView(b, { command: "open", bytesSlot: 0, permissions: [] }, [
          makePdfFixture(),
        ]),
      "PermissionDenied",
    );
    callView(b, { command: "open", bytesSlot: 0, permissions: ["Read"] }, [
      makePdfFixture(),
    ]);
    const hit = callView(b, {
      command: "hit_test",
      pageIndex: 0,
      x: 100,
      y: 100,
    });
    const pageId = hit["pageId"] as string;
    expectWasmError(
      () => callView(b, { command: "rotate_page", pageId, degrees: 90 }),
      "PermissionDenied",
    );
    callView(b, { command: "open", bytesSlot: 0 }, [makePdfFixture()]);
    const hitRw = callView(b, {
      command: "hit_test",
      pageIndex: 0,
      x: 100,
      y: 100,
    });
    const pageIdRw = hitRw["pageId"] as string;
    expectWasmError(
      () =>
        callView(b, {
          command: "rotate_page",
          pageId: pageIdRw,
          degrees: 90,
          permissions: ["Read"],
        }),
      "PermissionDenied",
    );
    const saved = callView(b, { command: "save" });
    expect(
      b.takeOutput(saved["outputSlot"] as number).byteLength,
    ).toBeGreaterThan(0);
    b.close();
  }

  // Strict single-format and single-authority isolation on view moon.pkgs
  const viewPkgForbidden: Record<string, string[]> = {
    "modules/ffi-wasm/src/view/docx/moon.pkg": [
      "spreadsheet",
      "presentation",
      "pdf",
      "document/edit",
      "document/docx",
    ],
    "modules/ffi-wasm/src/view/xlsx/moon.pkg": [
      "document",
      "presentation",
      "pdf",
      "spreadsheet/edit",
      "spreadsheet/xlsx",
    ],
    "modules/ffi-wasm/src/view/pptx/moon.pkg": [
      "spreadsheet",
      "document",
      "pdf",
      "presentation/edit",
      "presentation/pptx",
    ],
    "modules/ffi-wasm/src/view/pdf/moon.pkg": [
      "ooxml",
      "document",
      "spreadsheet",
      "presentation",
      "pdf/edit",
      "pdf/reader",
    ],
  };
  for (const [rel, forbidden] of Object.entries(viewPkgForbidden)) {
    const content = fs.readFileSync(path.join(REPO_ROOT, rel), "utf-8");
    for (const token of forbidden) {
      expect(content.includes(`/${token}`)).toBe(false);
    }
  }
}

function makeProportionalSfnt(): Uint8Array {
  const entries: ReadonlyArray<readonly [number, number]> = [
    [0x0020, 280], // space
    [0x0057, 960], // 'W'
    [0x0069, 240], // 'i'
    [0x4e2d, 1000], // '中'
    [0x6587, 1000], // '文'
    [0x6d4b, 1000], // '测'
    [0x8bd5, 1000], // '试'
  ];
  const numGlyphs = entries.length + 1;
  const u16 = (v: number): number[] => [(v >>> 8) & 0xff, v & 0xff];
  const u32 = (v: number): number[] => [
    (v >>> 24) & 0xff,
    (v >>> 16) & 0xff,
    (v >>> 8) & 0xff,
    v & 0xff,
  ];
  const head = new Uint8Array(54);
  new DataView(head.buffer).setUint16(18, 1000, false); // unitsPerEm=1000
  const hhea = new Uint8Array(36);
  const hheaV = new DataView(hhea.buffer);
  hheaV.setInt16(4, 800, false); // ascent
  hheaV.setInt16(6, -200, false); // descent
  hheaV.setUint16(34, numGlyphs, false); // numberOfHMetrics
  const maxp = new Uint8Array(6);
  new DataView(maxp.buffer).setUint16(4, numGlyphs, false);
  const hmtx = new Uint8Array(numGlyphs * 4);
  const hmtxV = new DataView(hmtx.buffer);
  hmtxV.setUint16(0, 500, false); // .notdef
  for (let i = 0; i < entries.length; i += 1) {
    hmtxV.setUint16((i + 1) * 4, entries[i]![1], false);
  }
  const segCount = entries.length + 1;
  const fmt4: number[] = [
    ...u16(4),
    ...u16(16 + segCount * 8),
    ...u16(0),
    ...u16(segCount * 2),
    ...u16(2),
    ...u16(0),
    ...u16(segCount * 2 - 2),
  ];
  for (const [cp] of entries) fmt4.push(...u16(cp));
  fmt4.push(...u16(0xffff), ...u16(0));
  for (const [cp] of entries) fmt4.push(...u16(cp));
  fmt4.push(...u16(0xffff));
  for (let i = 0; i < entries.length; i += 1) {
    fmt4.push(...u16((i + 1 - entries[i]![0]) & 0xffff));
  }
  fmt4.push(...u16(1));
  for (let i = 0; i < segCount; i += 1) fmt4.push(...u16(0));
  const cmap = new Uint8Array([
    ...u16(0),
    ...u16(1),
    ...u16(3),
    ...u16(1),
    ...u32(12),
    ...fmt4,
  ]);
  const tables: ReadonlyArray<readonly [string, Uint8Array]> = [
    ["cmap", cmap],
    ["head", head],
    ["hhea", hhea],
    ["hmtx", hmtx],
    ["maxp", maxp],
  ];
  const headerSize = 12 + tables.length * 16;
  let offset = headerSize;
  const header: number[] = [
    ...u32(0x00010000),
    ...u16(tables.length),
    ...u16(64),
    ...u16(2),
    ...u16(tables.length * 16 - 64),
  ];
  const chunks: Uint8Array[] = [];
  for (const [tag, body] of tables) {
    for (let i = 0; i < 4; i += 1) header.push(tag.charCodeAt(i));
    header.push(...u32(0), ...u32(offset), ...u32(body.byteLength));
    const padded = new Uint8Array((body.byteLength + 3) & ~3);
    padded.set(body);
    chunks.push(padded);
    offset += padded.byteLength;
  }
  const out = new Uint8Array(offset);
  out.set(header, 0);
  let cursor = headerSize;
  for (const chunk of chunks) {
    out.set(chunk, cursor);
    cursor += chunk.byteLength;
  }
  return out;
}

export async function runViewSelectionGeometryChecks(): Promise<void> {
  const fontBytes = makeProportionalSfnt();

  // 1. view-docx: proportional "iii" vs "WWW" vs CJK "中文测试", viewport transform, and wrapping
  {
    const b = await createArtifactSession(
      "view-docx",
      loadWasm("view-docx.wasm"),
    );
    const opened = callView(
      b,
      {
        command: "open",
        bytesSlot: 0,
        fonts: [
          { faceId: "1", version: "1", family: "Noto Sans", sfntSlot: 1 },
        ],
      },
      [makeDocxFixture(), fontBytes],
    );
    const pid = (opened["paragraphIds"] as string[])[0] ?? "1";
    const measureEnd = (text: string, offset: number) => {
      callView(b, {
        command: "replace_paragraph_text",
        paragraphId: pid,
        text,
      });
      return callView(b, {
        command: "selection_geometry",
        paragraphId: pid,
        startUtf16: 0,
        endUtf16: offset,
      }) as {
        caretRect: { x: number; y: number; w: number; h: number };
        highlightRects: Array<{ x: number; y: number; w: number; h: number }>;
      };
    };
    const geoIii = measureEnd("iii", 3);
    const geoWww = measureEnd("WWW", 3);
    const geoCjk = measureEnd("中文测试", 4);

    expect(geoWww.caretRect.x).toBeGreaterThan(geoIii.caretRect.x + 10);
    expect(geoCjk.caretRect.x).not.toBe(geoIii.caretRect.x);
    expect(geoCjk.caretRect.x).not.toBe(geoWww.caretRect.x);
    expect(geoIii.caretRect.x).not.toBe(24 + 3 * 7);
    expect(geoWww.caretRect.x).not.toBe(24 + 3 * 7);
    expect(geoCjk.caretRect.x).not.toBe(24 + 4 * 7);
    expect(geoWww.highlightRects[0]!.w).toBeGreaterThan(
      geoIii.highlightRects[0]!.w + 10,
    );

    const scaled = callView(b, {
      command: "selection_geometry",
      paragraphId: pid,
      startUtf16: 0,
      endUtf16: 4,
      viewport: {
        scrollX: 10,
        scrollY: 20,
        width: 640,
        height: 480,
        zoom: 2,
      },
    }) as { caretRect: { x: number; y: number; w: number; h: number } };
    expect(scaled.caretRect.x).toBeCloseTo((geoCjk.caretRect.x - 10) * 2, 5);
    expect(scaled.caretRect.y).toBeCloseTo((geoCjk.caretRect.y - 20) * 2, 5);

    const longText = "WWW ".repeat(40).trim();
    callView(b, {
      command: "replace_paragraph_text",
      paragraphId: pid,
      text: longText,
    });
    const startGeo = callView(b, {
      command: "selection_geometry",
      paragraphId: pid,
      startUtf16: 0,
      endUtf16: 0,
    }) as { caretRect: { x: number; y: number } };
    const wrapGeo = callView(b, {
      command: "selection_geometry",
      paragraphId: pid,
      startUtf16: 0,
      endUtf16: longText.length,
    }) as {
      caretRect: { x: number; y: number };
      highlightRects: Array<{ x: number; y: number; w: number; h: number }>;
    };
    expect(wrapGeo.caretRect.y).toBeGreaterThan(startGeo.caretRect.y);
    expect(wrapGeo.highlightRects.length).toBeGreaterThanOrEqual(2);
    b.close();
  }

  // 1b. P0-B & P1-B: view-docx cross-paragraph merge -> project -> undo restores layout/selection/hit_test
  //     and O(log P) selection_geometry works accurately across multi-page documents & multi-page paragraphs.
  {
    const b = await createArtifactSession(
      "view-docx",
      loadWasm("view-docx.wasm"),
    );
    const opened = callView(
      b,
      {
        command: "open",
        bytesSlot: 0,
        fonts: [
          { faceId: "1", version: "1", family: "Noto Sans", sfntSlot: 1 },
        ],
      },
      [makeDocxFixture(), fontBytes],
    );
    const pids = opened["paragraphIds"] as string[];
    expect(pids.length).toBe(2);
    const pid1 = pids[0]!;
    const pid2 = pids[1]!;

    const preGeo2 = callView(b, {
      command: "selection_geometry",
      paragraphId: pid2,
      startUtf16: 0,
      endUtf16: 6,
    }) as {
      pageIndex: number;
      caretRect: { x: number; y: number; w: number; h: number };
      highlightRects: Array<{ x: number; y: number; w: number; h: number }>;
    };
    expect(preGeo2.highlightRects.length).toBeGreaterThan(0);
    const preHit2 = callView(b, {
      command: "hit_test",
      x: preGeo2.caretRect.x,
      y: preGeo2.caretRect.y + preGeo2.caretRect.h * 0.5,
    }) as {
      hit: boolean;
      paragraphId: string;
      utf16Offset: number;
      pageIndex: number;
      x: number;
      y: number;
    };
    expect(preHit2.hit).toBe(true);
    expect(preHit2.paragraphId).toBe(pid2);

    // Cross-paragraph merge deletes pid2, then project commits 1-paragraph layout_doc.
    callView(b, {
      command: "replace_cross_paragraph_text",
      startParagraphId: pid1,
      startOffset: 5,
      endParagraphId: pid2,
      endOffset: 6,
      replacement: " Merged ",
    });
    const projMerged = callView(b, {
      command: "project",
      viewport: {
        scrollX: 0,
        scrollY: 0,
        width: 800,
        height: 900,
        zoom: 1,
      },
    });
    expect((projMerged["byteLength"] as number) > 0).toBe(true);
    expect(projMerged["didFullRebuild"]).toBe(true);
    expect(projMerged["didColdPaginate"]).toBe(true);
    expect(callView(b, { command: "paragraph_count" })["count"] as number).toBe(
      1,
    );

    // Codex R2 P1-04: plain-text edit AFTER structural merge MUST stay incremental
    // (no full rebuild, no cold paginate, shapes only 1 paragraph)!
    callView(b, {
      command: "replace_paragraph_text",
      paragraphId: pid1,
      text: "Incremental After Merge",
    });
    const projIncAfterMerge = callView(b, {
      command: "project",
      viewport: {
        scrollX: 0,
        scrollY: 0,
        width: 800,
        height: 900,
        zoom: 1,
      },
    });
    expect((projIncAfterMerge["byteLength"] as number) > 0).toBe(true);
    expect(projIncAfterMerge["didFullRebuild"]).toBe(false);
    expect(projIncAfterMerge["didColdPaginate"]).toBe(false);
    expect(projIncAfterMerge["reshapedParagraphs"]).toBe(1);
    expect(projIncAfterMerge["fullRebuildCount"]).toBe(
      projMerged["fullRebuildCount"],
    );
    expect(projIncAfterMerge["coldPaginateCount"]).toBe(
      projMerged["coldPaginateCount"],
    );

    // Undo plain-text edit stays incremental too!
    callView(b, { command: "undo" });
    const projUndoPlain = callView(b, {
      command: "project",
      viewport: {
        scrollX: 0,
        scrollY: 0,
        width: 800,
        height: 900,
        zoom: 1,
      },
    });
    expect(projUndoPlain["didFullRebuild"]).toBe(false);
    expect(projUndoPlain["didColdPaginate"]).toBe(false);
    expect(projUndoPlain["reshapedParagraphs"]).toBe(1);

    // Undo structural merge MUST rebuild layout_doc and restore pid2 geometry & hit_test exactly.
    callView(b, { command: "undo" });
    expect(callView(b, { command: "paragraph_count" })["count"] as number).toBe(
      2,
    );
    const postGeo2 = callView(b, {
      command: "selection_geometry",
      paragraphId: pid2,
      startUtf16: 0,
      endUtf16: 6,
    }) as {
      pageIndex: number;
      caretRect: { x: number; y: number; w: number; h: number };
      highlightRects: Array<{ x: number; y: number; w: number; h: number }>;
    };
    expect(postGeo2.pageIndex).toBe(preGeo2.pageIndex);
    expect(postGeo2.caretRect).toEqual(preGeo2.caretRect);
    expect(postGeo2.highlightRects).toEqual(preGeo2.highlightRects);
    const postHit2 = callView(b, {
      command: "hit_test",
      x: preGeo2.caretRect.x,
      y: preGeo2.caretRect.y + preGeo2.caretRect.h * 0.5,
    }) as {
      hit: boolean;
      paragraphId: string;
      utf16Offset: number;
      pageIndex: number;
      x: number;
      y: number;
    };
    expect(postHit2.hit).toBe(true);
    expect(postHit2.paragraphId).toBe(pid2);
    expect(postHit2.x).toBeCloseTo(preHit2.x, 5);
    expect(postHit2.y).toBeCloseTo(preHit2.y, 5);

    // Redo -> project -> undo a second time stays rock-solid.
    callView(b, { command: "redo" });
    callView(b, {
      command: "project",
      viewport: { scrollX: 0, scrollY: 0, width: 800, height: 900, zoom: 1 },
    });
    expect(callView(b, { command: "paragraph_count" })["count"] as number).toBe(
      1,
    );
    callView(b, { command: "undo" });
    const postGeo2Again = callView(b, {
      command: "selection_geometry",
      paragraphId: pid2,
      startUtf16: 0,
      endUtf16: 6,
    }) as {
      caretRect: { x: number; y: number; w: number; h: number };
      highlightRects: Array<{ x: number; y: number; w: number; h: number }>;
    };
    expect(postGeo2Again.caretRect).toEqual(preGeo2.caretRect);
    expect(postGeo2Again.highlightRects).toEqual(preGeo2.highlightRects);
    b.close();

    // Carbon P1-2 (P1-04): non-structural table-cell replace_paragraph_text updates rendered WOSC
    // before and after undo in built view-docx.wasm.
    {
      const tableDocx = makeZip([
        [
          "[Content_Types].xml",
          enc.encode(
            '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/></Types>',
          ),
        ],
        [
          "_rels/.rels",
          enc.encode(
            '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/></Relationships>',
          ),
        ],
        [
          "word/document.xml",
          enc.encode(
            '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body><w:tbl><w:tblGrid><w:gridCol w:w="2400"/><w:gridCol w:w="2400"/></w:tblGrid><w:tr><w:tc><w:p><w:r><w:t>CellAlpha</w:t></w:r></w:p></w:tc><w:tc><w:p><w:r><w:t>CellBeta</w:t></w:r></w:p></w:tc></w:tr></w:tbl><w:sectPr/></w:body></w:document>',
          ),
        ],
      ]);
      const bt = await createArtifactSession(
        "view-docx",
        loadWasm("view-docx.wasm"),
      );
      const openedTbl = callView(
        bt,
        {
          command: "open",
          bytesSlot: 0,
          fonts: [
            { faceId: "1", version: "1", family: "Noto Sans", sfntSlot: 1 },
          ],
        },
        [tableDocx, fontBytes],
      );
      const cellPid = (openedTbl["paragraphIds"] as string[])[0]!;
      const vp = { scrollX: 0, scrollY: 0, width: 800, height: 900, zoom: 1 };
      const p0 = callView(bt, { command: "project", viewport: vp });
      expect(bt.takeOutput(p0["outputSlot"] as number).length).toBeGreaterThan(
        0,
      );

      callView(bt, {
        command: "replace_paragraph_text",
        paragraphId: cellPid,
        text: "ZZZZ_CELL_UPDATED",
      });
      const p1 = callView(bt, { command: "project", viewport: vp });
      const w1 = bt.takeOutput(p1["outputSlot"] as number);
      expect(p1["didFullRebuild"]).toBe(true);
      expect(p1["overlayOnly"]).toBe(false);
      expect((p1["builtContentNodes"] as number) > 0).toBe(true);

      const pNoop = callView(bt, { command: "project", viewport: vp });
      const wNoop = bt.takeOutput(pNoop["outputSlot"] as number);
      expect(pNoop["overlayOnly"]).toBe(true);
      expect(w1.length).toBeGreaterThan(wNoop.length);

      callView(bt, { command: "undo" });
      const p2 = callView(bt, { command: "project", viewport: vp });
      const w2 = bt.takeOutput(p2["outputSlot"] as number);
      expect(p2["didFullRebuild"]).toBe(true);
      expect(p2["overlayOnly"]).toBe(false);
      expect((p2["builtContentNodes"] as number) > 0).toBe(true);
      expect(w2.length).toBeGreaterThan(wNoop.length);
      bt.close();
    }

    // Multi-page O(log P) selection_geometry including a paragraph that splits across pages.
    const xml = (s: string) => enc.encode(s);
    const wNs = "http://schemas.openxmlformats.org/wordprocessingml/2006/main";
    const paras: string[] = [];
    for (let i = 0; i < 40; i += 1) {
      paras.push(`<w:p><w:r><w:t>WWW iii ${i}</w:t></w:r></w:p>`);
    }
    // Paragraph 40 spans > 1 full page of wrapped lines.
    const multiPageParaText = "WWW iii ".repeat(360).trim();
    paras.push(`<w:p><w:r><w:t>${multiPageParaText}</w:t></w:r></w:p>`);
    for (let i = 41; i < 90; i += 1) {
      paras.push(`<w:p><w:r><w:t>WWW iii ${i}</w:t></w:r></w:p>`);
    }
    const multiDocx = makeZip([
      [
        "[Content_Types].xml",
        xml(
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/></Types>',
        ),
      ],
      [
        "_rels/.rels",
        xml(
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/></Relationships>',
        ),
      ],
      [
        "word/document.xml",
        xml(
          `<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w:document xmlns:w="${wNs}"><w:body>${paras.join("")}<w:sectPr/></w:body></w:document>`,
        ),
      ],
    ]);
    const bm = await createArtifactSession(
      "view-docx",
      loadWasm("view-docx.wasm"),
    );
    const openedMulti = callView(
      bm,
      {
        command: "open",
        bytesSlot: 0,
        fonts: [
          { faceId: "1", version: "1", family: "Noto Sans", sfntSlot: 1 },
        ],
      },
      [multiDocx, fontBytes],
    );
    const mpids = openedMulti["paragraphIds"] as string[];
    expect(mpids.length).toBe(90);
    const firstGeo = callView(bm, {
      command: "selection_geometry",
      paragraphId: mpids[0]!,
      startUtf16: 0,
      endUtf16: 7,
    }) as {
      pageIndex: number;
      highlightRects: Array<{ y: number }>;
    };
    const splitStartGeo = callView(bm, {
      command: "selection_geometry",
      paragraphId: mpids[40]!,
      startUtf16: 0,
      endUtf16: 10,
    }) as {
      pageIndex: number;
      highlightRects: Array<{ y: number }>;
    };
    const splitEndGeo = callView(bm, {
      command: "selection_geometry",
      paragraphId: mpids[40]!,
      startUtf16: 0,
      endUtf16: multiPageParaText.length,
    }) as {
      pageIndex: number;
      caretRect: { y: number };
      highlightRects: Array<{ y: number }>;
    };
    const lastGeo = callView(bm, {
      command: "selection_geometry",
      paragraphId: mpids[89]!,
      startUtf16: 0,
      endUtf16: 7,
    }) as {
      pageIndex: number;
      highlightRects: Array<{ y: number }>;
    };
    expect(firstGeo.pageIndex).toBe(0);
    expect(firstGeo.highlightRects.length).toBeGreaterThan(0);
    expect(splitEndGeo.pageIndex).toBeGreaterThan(splitStartGeo.pageIndex);
    expect(splitEndGeo.highlightRects.length).toBeGreaterThan(20);
    expect(lastGeo.pageIndex).toBeGreaterThanOrEqual(splitEndGeo.pageIndex);
    expect(lastGeo.highlightRects.length).toBeGreaterThan(0);
    bm.close();
  }

  // 2. view-xlsx: exact cell rect from sheet column widths & row heights
  {
    const b = await createArtifactSession(
      "view-xlsx",
      loadWasm("view-xlsx.wasm"),
    );
    callView(
      b,
      {
        command: "open",
        bytesSlot: 0,
        fonts: [
          { faceId: "1", version: "1", family: "Noto Sans", sfntSlot: 1 },
        ],
      },
      [makeXlsxFixture(), fontBytes],
    );
    const a1 = callView(b, {
      command: "selection_geometry",
      sheetName: "Sheet1",
      coord: "A1",
    }) as { cellRect: { x: number; y: number; w: number; h: number } };
    const b2 = callView(b, {
      command: "selection_geometry",
      sheetName: "Sheet1",
      coord: "B2",
    }) as { cellRect: { x: number; y: number; w: number; h: number } };
    expect(a1.cellRect).toEqual({ x: 0, y: 0, w: 88, h: 20 });
    expect(b2.cellRect).toEqual({ x: 88, y: 20, w: 88, h: 20 });
    b.close();
  }

  // 3. view-pptx: shape bounds and proportional shaped-text caret
  {
    const b = await createArtifactSession(
      "view-pptx",
      loadWasm("view-pptx.wasm"),
    );
    const opened = callView(
      b,
      {
        command: "open",
        bytesSlot: 0,
        fonts: [
          { faceId: "1", version: "1", family: "Noto Sans", sfntSlot: 1 },
        ],
      },
      [makePptxFixture(), fontBytes],
    );
    const sid = (opened["slideIds"] as string[])[0] ?? "1";
    callView(b, {
      command: "set_shape_text",
      slideId: sid,
      shapeId: 2,
      paragraphs: ["iii"],
    });
    const pIii = callView(b, {
      command: "selection_geometry",
      slideIndex: 0,
      shapeId: 2,
      startUtf16: 0,
      endUtf16: 3,
    }) as {
      shapeRect: { x: number; y: number; w: number; h: number };
      caretRect: { x: number; y: number };
    };
    callView(b, {
      command: "set_shape_text",
      slideId: sid,
      shapeId: 2,
      paragraphs: ["WWW"],
    });
    const pWww = callView(b, {
      command: "selection_geometry",
      slideIndex: 0,
      shapeId: 2,
      startUtf16: 0,
      endUtf16: 3,
    }) as { caretRect: { x: number; y: number } };
    expect(pIii.shapeRect.w).toBeGreaterThan(0);
    expect(pWww.caretRect.x).toBeGreaterThan(pIii.caretRect.x + 10);
    b.close();
  }

  // 4. view-pdf: rotated page viewport rect
  {
    const b = await createArtifactSession(
      "view-pdf",
      loadWasm("view-pdf.wasm"),
    );
    callView(b, { command: "open", bytesSlot: 0 }, [makePdfFixture()]);
    const g0 = callView(b, {
      command: "selection_geometry",
      pageIndex: 0,
    }) as {
      pageId: string;
      rotation: number;
      pageRect: { x: number; y: number; w: number; h: number };
    };
    expect(g0.rotation).toBe(0);
    expect(g0.pageRect).toEqual({ x: 0, y: 0, w: 612, h: 792 });
    callView(b, {
      command: "rotate_page",
      pageId: g0.pageId,
      degrees: 90,
    });
    const g90 = callView(b, {
      command: "selection_geometry",
      pageIndex: 0,
    }) as {
      rotation: number;
      pageRect: { x: number; y: number; w: number; h: number };
    };
    expect(g90.rotation).toBe(90);
    expect(g90.pageRect).toEqual({ x: 0, y: 0, w: 792, h: 612 });
    b.close();
  }
}
