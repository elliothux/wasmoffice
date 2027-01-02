import { describe, expect, test } from "bun:test";
import { openDocx } from "../../docx/src/index.js";
import { openPdf } from "../../pdf/src/index.js";
import { openPptx } from "../../pptx/src/index.js";
import { openXlsx } from "../../xlsx/src/index.js";
import { WasmOfficeError, openOutputExporter } from "../src/index.js";
import {
  dec,
  enc,
  expectWasmError,
  loadWasm,
  makeDocxFixture,
  makePdfFixture,
  makePptxFixture,
  makeXlsxFixture,
  makeZip,
} from "./fixtures.js";
import {
  runViewAuthorityChecks,
  runViewSelectionGeometryChecks,
} from "./view-authority.js";

function makeDocxWithTableAndRevision(): Uint8Array {
  const xml = (s: string) => enc.encode(s);
  return makeZip([
    [
      "[Content_Types].xml",
      xml(
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/><Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/></Types>',
      ),
    ],
    [
      "_rels/.rels",
      xml(
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/></Relationships>',
      ),
    ],
    [
      "word/_rels/document.xml.rels",
      xml(
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/></Relationships>',
      ),
    ],
    [
      "word/styles.xml",
      xml(
        '<?xml version="1.0" encoding="UTF-8"?><w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"/>',
      ),
    ],
    [
      "word/document.xml",
      xml(
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body><w:p><w:r><w:t>Hello Wasm</w:t></w:r></w:p><w:p><w:r><w:t>Second Line</w:t></w:r></w:p><w:tbl><w:tblGrid><w:gridCol w:w="2400"/><w:gridCol w:w="2400"/></w:tblGrid><w:tr><w:tc><w:p><w:r><w:t>R0C0</w:t></w:r></w:p></w:tc><w:tc><w:p><w:r><w:t>R0C1</w:t></w:r></w:p></w:tc></w:tr></w:tbl><w:p><w:ins w:id="9" w:author="Alice" w:date="2027-01-01T00:00:00Z"><w:r><w:t>Added</w:t></w:r></w:ins></w:p><w:sectPr/></w:body></w:document>',
      ),
    ],
  ]);
}

function makePptxWithTableAndPicture(): Uint8Array {
  const xml = (s: string) => enc.encode(s);
  const pNs = "http://schemas.openxmlformats.org/presentationml/2006/main";
  const aNs = "http://schemas.openxmlformats.org/drawingml/2006/main";
  const rNs =
    "http://schemas.openxmlformats.org/officeDocument/2006/relationships";
  const png1x1 = new Uint8Array([
    0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00, 0x00, 0x00, 0x0d,
    0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
    0x08, 0x06, 0x00, 0x00, 0x00, 0x1f, 0x15, 0xc4, 0x89, 0x00, 0x00, 0x00,
    0x0a, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9c, 0x63, 0x00, 0x01, 0x00, 0x00,
    0x05, 0x00, 0x01, 0x0d, 0x0a, 0x2d, 0xb4, 0x00, 0x00, 0x00, 0x00, 0x49,
    0x45, 0x4e, 0x44, 0xae, 0x42, 0x60, 0x82,
  ]);
  return makeZip([
    [
      "[Content_Types].xml",
      xml(
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Default Extension="png" ContentType="image/png"/><Override PartName="/ppt/presentation.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml"/><Override PartName="/ppt/theme/theme1.xml" ContentType="application/vnd.openxmlformats-officedocument.theme+xml"/><Override PartName="/ppt/slideMasters/slideMaster1.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.slideMaster+xml"/><Override PartName="/ppt/slideLayouts/slideLayout1.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.slideLayout+xml"/><Override PartName="/ppt/slides/slide1.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.slide+xml"/></Types>',
      ),
    ],
    [
      "_rels/.rels",
      xml(
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="ppt/presentation.xml"/></Relationships>',
      ),
    ],
    [
      "ppt/presentation.xml",
      xml(
        `<?xml version="1.0" encoding="UTF-8" standalone="yes"?><p:presentation xmlns:p="${pNs}" xmlns:r="${rNs}"><p:sldMasterIdLst><p:sldMasterId id="2147483648" r:id="rIdMaster1"/></p:sldMasterIdLst><p:sldSz cx="9144000" cy="6858000"/><p:sldIdLst><p:sldId id="256" r:id="rId1"/></p:sldIdLst></p:presentation>`,
      ),
    ],
    [
      "ppt/_rels/presentation.xml.rels",
      xml(
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rIdTheme1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/theme" Target="theme/theme1.xml"/><Relationship Id="rIdMaster1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideMaster" Target="slideMasters/slideMaster1.xml"/><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide" Target="slides/slide1.xml"/></Relationships>',
      ),
    ],
    [
      "ppt/theme/theme1.xml",
      xml(
        `<?xml version="1.0" encoding="UTF-8" standalone="yes"?><a:theme xmlns:a="${aNs}" name="Office Theme"><a:themeElements><a:clrScheme name="Office"><a:accent1><a:srgbClr val="4472C4"/></a:accent1></a:clrScheme><a:fontScheme name="Office"><a:majorFont><a:latin typeface="Calibri"/></a:majorFont><a:minorFont><a:latin typeface="Calibri"/></a:minorFont></a:fontScheme><a:fmtScheme name="Office"/></a:themeElements></a:theme>`,
      ),
    ],
    [
      "ppt/slideMasters/slideMaster1.xml",
      xml(
        `<?xml version="1.0" encoding="UTF-8" standalone="yes"?><p:sldMaster xmlns:p="${pNs}" xmlns:a="${aNs}" xmlns:r="${rNs}"><p:cSld><p:spTree><p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/></p:spTree></p:cSld><p:sldLayoutIdLst><p:sldLayoutId id="2147483649" r:id="rIdLayout1"/></p:sldLayoutIdLst></p:sldMaster>`,
      ),
    ],
    [
      "ppt/slideMasters/_rels/slideMaster1.xml.rels",
      xml(
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rIdLayout1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideLayout" Target="../slideLayouts/slideLayout1.xml"/><Relationship Id="rIdTheme1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/theme" Target="../theme/theme1.xml"/></Relationships>',
      ),
    ],
    [
      "ppt/slideLayouts/slideLayout1.xml",
      xml(
        `<?xml version="1.0" encoding="UTF-8" standalone="yes"?><p:sldLayout xmlns:p="${pNs}" xmlns:a="${aNs}" type="blank"><p:cSld name="Blank"><p:spTree><p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/></p:spTree></p:cSld></p:sldLayout>`,
      ),
    ],
    [
      "ppt/slideLayouts/_rels/slideLayout1.xml.rels",
      xml(
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rIdMaster1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideMaster" Target="../slideMasters/slideMaster1.xml"/></Relationships>',
      ),
    ],
    ["ppt/media/image1.png", png1x1],
    [
      "ppt/slides/slide1.xml",
      xml(
        `<?xml version="1.0" encoding="UTF-8" standalone="yes"?><p:sld xmlns:p="${pNs}" xmlns:a="${aNs}" xmlns:r="${rNs}"><p:cSld><p:spTree><p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/><p:sp><p:nvSpPr><p:cNvPr id="2" name="Title"/><p:cNvSpPr txBox="1"/><p:nvPr/></p:nvSpPr><p:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="1000000" cy="500000"/></a:xfrm></p:spPr><p:txBody><a:bodyPr/><a:lstStyle/><a:p><a:r><a:t>Slide One</a:t></a:r></a:p></p:txBody></p:sp><p:pic><p:nvPicPr><p:cNvPr id="4" name="Pic"/><p:cNvPicPr/><p:nvPr/></p:nvPicPr><p:blipFill><a:blip r:embed="rIdImg1"/><a:stretch><a:fillRect/></a:stretch></p:blipFill><p:spPr><a:xfrm><a:off x="100000" y="600000"/><a:ext cx="500000" cy="500000"/></a:xfrm></p:spPr></p:pic><p:graphicFrame><p:nvGraphicFramePr><p:cNvPr id="5" name="Table"/><p:cNvGraphicFramePr/><p:nvPr/></p:nvGraphicFramePr><p:xfrm><a:off x="700000" y="600000"/><a:ext cx="2000000" cy="800000"/></p:xfrm><a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/table"><a:tbl><a:tblGrid><a:gridCol w="1000000"/><a:gridCol w="1000000"/></a:tblGrid><a:tr h="400000"><a:tc><a:txBody><a:bodyPr/><a:lstStyle/><a:p><a:r><a:t>A</a:t></a:r></a:p></a:txBody></a:tc><a:tc><a:txBody><a:bodyPr/><a:lstStyle/><a:p><a:r><a:t>B</a:t></a:r></a:p></a:txBody></a:tc></a:tr></a:tbl></a:graphicData></a:graphic></p:graphicFrame></p:spTree></p:cSld></p:sld>`,
      ),
    ],
    [
      "ppt/slides/_rels/slide1.xml.rels",
      xml(
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rIdLayout1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideLayout" Target="../slideLayouts/slideLayout1.xml"/><Relationship Id="rIdImg1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="../media/image1.png"/></Relationships>',
      ),
    ],
  ]);
}

function makeTwoPagePdfWithFormAndSecret(): Uint8Array {
  const s1 = "BT /F1 12 Tf 72 720 Td (TOP_SECRET_TOKEN PublicLine) Tj ET";
  const objects = [
    "<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [6 0 R] >> >>",
    "<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 /MediaBox [0 0 612 792] >>",
    "<< /Type /Page /Parent 2 0 R /Resources << /Font << /F1 7 0 R >> >> /Contents 5 0 R /Annots [6 0 R] >>",
    "<< /Type /Page /Parent 2 0 R >>",
    `<< /Length ${s1.length} >>\nstream\n${s1}\nendstream`,
    "<< /Type /Annot /Subtype /Widget /FT /Tx /T (FullName) /V (Initial) /Rect [72 650 250 680] /P 3 0 R >>",
    "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
  ];
  let out = "%PDF-1.4\n";
  const offsets: number[] = [];
  for (let i = 0; i < objects.length; i += 1) {
    offsets.push(out.length);
    out += `${i + 1} 0 obj\n${objects[i]}\nendobj\n`;
  }
  const xrefOff = out.length;
  out += `xref\n0 ${objects.length + 1}\n0000000000 65535 f \n`;
  for (const off of offsets) {
    out += `${String(off).padStart(10, "0")} 00000 n \n`;
  }
  out += `trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\nstartxref\n${xrefOff}\n%%EOF\n`;
  return enc.encode(out);
}

describe("P58.8A-8E wired SDK capabilities", () => {
  test("DOCX 8A formatting, cross-paragraph merge, tables, comments, bookmarks, and revisions", async () => {
    const docx = await openDocx(makeDocxWithTableAndRevision(), {
      wasm: loadWasm("docx.wasm"),
    });
    const ids = docx.paragraphIds();
    expect(ids.length).toBeGreaterThanOrEqual(2);
    docx.setParagraphStyle(ids[0]!, "Heading1");
    docx.setParagraphList(ids[0]!, 1, 0);
    docx.setRunFormat(ids[0]!, 0, 5, {
      bold: true,
      italic: true,
      colorHex: "FF0000",
    });

    const tablesBefore = docx.tables();
    expect(tablesBefore.length).toBe(1);
    const tid = tablesBefore[0]!.tableId;
    expect(tablesBefore[0]!.rowCount).toBe(1);
    expect(tablesBefore[0]!.colCount).toBe(2);
    docx.insertTableRow(tid, 1);
    docx.insertTableCol(tid, 2, 1800);
    let tablesNow = docx.tables();
    expect(tablesNow[0]!.rowCount).toBe(2);
    expect(tablesNow[0]!.colCount).toBe(3);
    docx.deleteTableCol(tid, 2);
    docx.deleteTableRow(tid, 1);
    tablesNow = docx.tables();
    expect(tablesNow[0]!.rowCount).toBe(1);
    expect(tablesNow[0]!.colCount).toBe(2);

    const added = docx.addComment(ids[0]!, 0, 5, "Bob", "Review me");
    expect(docx.comments().some((c) => c.id === added.commentId)).toBe(true);
    docx.deleteComment(added.commentId);
    expect(docx.comments().some((c) => c.id === added.commentId)).toBe(false);

    const bm = docx.addBookmark(ids[0]!, 0, 5, "intro_bm");
    expect(bm.bookmarkId.length).toBeGreaterThan(0);

    const revs = docx.revisions();
    expect(revs.length).toBe(1);
    docx.acceptRevision(revs[0]!.id);
    expect(docx.revisions().length).toBe(0);

    docx.replaceCrossParagraphText(ids[0]!, 5, ids[1]!, 6, " + ");
    expect(docx.paragraphText(ids[0]!)).toBe("Hello +  Line");

    const saved = docx.save();
    docx.close();

    const reopened = await openDocx(saved.bytes, {
      wasm: loadWasm("docx.wasm"),
    });
    expect(reopened.paragraphText(reopened.paragraphIds()[0]!)).toBe(
      "Hello +  Line",
    );
    reopened.close();
  });

  test("XLSX 8B sheet management, copyRange, row/col ops, calcMode, and compactStorage", async () => {
    const xlsx = await openXlsx(makeXlsxFixture(), {
      wasm: loadWasm("xlsx.wasm"),
      calcMode: "automatic",
    });
    xlsx.addSheet("Data");
    xlsx.renameSheet("Data", "Sales");
    xlsx.copySheet("Sales", "SalesCopy");
    xlsx.moveSheet(2, 0);
    expect(xlsx.sheetNames()).toEqual(["SalesCopy", "Sheet1", "Sales"]);
    xlsx.deleteSheet("SalesCopy");
    expect(xlsx.sheetNames()).toEqual(["Sheet1", "Sales"]);

    xlsx.setCellFormula("Sheet1", "D1", "=B1+C1");
    xlsx.copyRange("Sheet1", "B1:D1", "Sales", "B1");
    xlsx.recalculate();
    expect(xlsx.getCell("Sales", "D1").value).toEqual({
      kind: "number",
      value: 30,
    });

    xlsx.insertRows("Sheet1", 1, 1);
    xlsx.insertCols("Sheet1", 1, 1);
    expect(xlsx.getCell("Sheet1", "C2").value).toEqual({
      kind: "number",
      value: 10,
    });
    xlsx.deleteCols("Sheet1", 1, 1);
    xlsx.deleteRows("Sheet1", 1, 1);
    expect(xlsx.getCell("Sheet1", "B1").value).toEqual({
      kind: "number",
      value: 10,
    });

    expect(xlsx.setCalcMode("manual")).toBe("manual");
    const compact = xlsx.compactStorage();
    expect(compact.stripsAfter).toBeGreaterThanOrEqual(0);
    const saved = xlsx.save();
    xlsx.close();

    const reopened = await openXlsx(saved.bytes, {
      wasm: loadWasm("xlsx.wasm"),
    });
    expect(reopened.sheetNames()).toEqual(["Sheet1", "Sales"]);
    reopened.close();
  });

  test("PPTX 8C slide lifecycle, bounds, picture style, and table cell editing", async () => {
    const pptx = await openPptx(makePptxWithTableAndPicture(), {
      wasm: loadWasm("pptx.wasm"),
    });
    const layouts = pptx.availableLayouts();
    expect(layouts.length).toBe(1);
    const added = pptx.addSlide({ layoutPart: layouts[0]! });
    expect(added.slideCount).toBe(2);
    const dup = pptx.duplicateSlide(pptx.slideShapes(0).slideId!);
    expect(dup.slideCount).toBe(3);
    pptx.moveSlide(dup.slideId, 0);
    expect(pptx.slideShapes(0).slideId).toBe(dup.slideId);
    pptx.deleteSlide(added.slideId);
    expect(pptx.slideCount()).toBe(2);

    const s0 = pptx.slideShapes(0);
    const sid = s0.slideId!;
    pptx.editShapeBounds(sid, 2, {
      x: 50000,
      y: 60000,
      cx: 1200000,
      cy: 600000,
    });
    pptx.editPictureStyle(sid, 4, { cropL: 10000, opacityPct: 75000 });
    pptx.editTableCellText(sid, 5, 0, 1, ["UpdatedCell"]);

    const after = pptx.slideShapes(0).shapes;
    const title = after.find((s) => s.shapeId === 2);
    const pic = after.find((s) => s.shapeId === 4);
    const tbl = after.find((s) => s.shapeId === 5);
    expect(title?.boundsEmu.x).toBe("50000");
    expect(pic?.pictureStyle?.cropL).toBe(10000);
    expect(pic?.pictureStyle?.opacityPct).toBe(75000);
    expect(tbl?.table?.rows[0]?.[1]).toEqual(["UpdatedCell"]);

    const saved = pptx.save();
    pptx.close();

    const reopened = await openPptx(saved.bytes, {
      wasm: loadWasm("pptx.wasm"),
    });
    const reTbl = reopened.slideShapes(0).shapes.find((s) => s.shapeId === 5);
    expect(reTbl?.table?.rows[0]?.[1]).toEqual(["UpdatedCell"]);
    reopened.close();
  });

  test("PDF 8D page ops, annotations, AcroForm fields, and verified redaction lifecycle", async () => {
    const pdf = await openPdf(makeTwoPagePdfWithFormAndSecret(), {
      wasm: loadWasm("pdf.wasm"),
    });
    const p0 = pdf.pageMeta(0).pageId;
    const p1 = pdf.pageMeta(1).pageId;
    pdf.reorderPages([p1, p0]);
    expect(pdf.pageMeta(0).pageId).toBe(p1);
    pdf.movePage(p0, 0);
    expect(pdf.pageMeta(0).pageId).toBe(p0);

    const annot = pdf.addAnnotation(
      p0,
      "Square",
      { llx: 10, lly: 20, urx: 100, ury: 80 },
      "Box",
      [0.2, 0.4, 0.8],
    );
    expect(pdf.annotations(p0).some((a) => a.id === annot.annotId)).toBe(true);
    pdf.moveAnnotation(p0, annot.annotId, {
      llx: 30,
      lly: 40,
      urx: 120,
      ury: 100,
    });
    pdf.deleteAnnotation(p0, annot.annotId);
    expect(pdf.annotations(p0).some((a) => a.id === annot.annotId)).toBe(false);

    const fields = pdf.formFields();
    expect(fields.some((f) => f.name === "FullName")).toBe(true);
    pdf.setFormField("FullName", "Ada Lovelace");
    expect(pdf.formFields().find((f) => f.name === "FullName")?.value).toBe(
      "Ada Lovelace",
    );

    const receipt = pdf.applyRedactions([
      { kind: "textMarker", pageIndex: 0, secretText: "TOP_SECRET_TOKEN" },
    ]);
    expect(receipt.verifiedZeroResidue).toBe(true);
    expect(dec.decode(receipt.bytes).includes("TOP_SECRET_TOKEN")).toBe(false);
    expect(pdf.redactionStatus().pendingRedactionId).toBe(receipt.redactionId);

    const confirmed = pdf.confirmRedactionReplacement(
      receipt.redactionId,
      true,
      true,
    );
    expect(confirmed.confirmed).toBe(true);
    expect(confirmed.canUndo).toBe(false);
    expect(confirmed.pendingRedactionId).toBeNull();

    pdf.deletePage(pdf.pageMeta(1).pageId);
    expect(pdf.pageCount()).toBe(1);
    pdf.close();
  });

  test("Output 8E on-demand print jobs, vector PDF export, and font license enforcement", async () => {
    const docxOut = await openOutputExporter("docx", makeDocxFixture(), {
      wasm: loadWasm("output-docx.wasm"),
    });
    const docxPrint = docxOut.exportPrintJob({
      paperSize: "a4",
      orientation: "portrait",
      scale: "fitToPage",
    });
    expect(docxPrint.selectedPages).toBe(1);
    expect(docxPrint.pages[0]!.woscBytes.slice(0, 4)).toEqual(
      enc.encode("WOSC"),
    );

    const docxPdf = docxOut.exportVectorPdf(undefined, {
      title: "Docx Vector Test",
      compressStreams: false,
    });
    const docxPdfText = dec.decode(docxPdf.pdfBytes);
    expect(docxPdfText.startsWith("%PDF-1.7")).toBe(true);
    expect(docxPdf.metrics.fullPageRasterFallbacks).toBe(0);
    expect(docxPdf.metrics.textDrawOps).toBeGreaterThan(0);
    expect(docxPdfText.includes("Hello Wasm")).toBe(true);

    expectWasmError(
      () =>
        docxOut.exportPrintJob({
          fontLicenses: [
            {
              faceId: 1,
              family: "Restricted",
              printAllowed: false,
              embedAllowed: false,
            },
          ],
        }),
      "PermissionDenied",
    );
    expectWasmError(
      () =>
        docxOut.exportVectorPdf(undefined, {
          fontLicenses: [
            {
              faceId: 1,
              family: "NoEmbed",
              printAllowed: true,
              embedAllowed: false,
            },
          ],
        }),
      "PermissionDenied",
    );
    docxOut.close();

    const xlsxOut = await openOutputExporter("xlsx", makeXlsxFixture(), {
      wasm: loadWasm("output-xlsx.wasm"),
    });
    const xlsxPdf = xlsxOut.exportVectorPdf(undefined, {
      compressStreams: false,
    });
    expect(dec.decode(xlsxPdf.pdfBytes).startsWith("%PDF-1.7")).toBe(true);
    expect(xlsxPdf.metrics.fullPageRasterFallbacks).toBe(0);
    xlsxOut.close();

    const pptxOut = await openOutputExporter("pptx", makePptxFixture(), {
      wasm: loadWasm("output-pptx.wasm"),
    });
    const pptxPdf = pptxOut.exportVectorPdf(undefined, {
      compressStreams: false,
    });
    expect(dec.decode(pptxPdf.pdfBytes).startsWith("%PDF-1.7")).toBe(true);
    expect(pptxPdf.metrics.fullPageRasterFallbacks).toBe(0);
    pptxOut.close();

    const pdfOut = await openOutputExporter("pdf", makePdfFixture(), {
      wasm: loadWasm("output-pdf.wasm"),
    });
    const pdfPrint = pdfOut.exportPrintJob({ pdfRotation: 90 });
    expect(pdfPrint.selectedPages).toBe(1);
    expect(pdfPrint.pages[0]!.pdfRotationDeg).toBe(90);
    expectWasmError(() => pdfOut.exportVectorPdf(), "UnsupportedConstruct");
    pdfOut.close();
  });

  test("P0-03: all 4 view-*.wasm delegate to sdk/wire/* and enforce Read-only PermissionDenied (open & per-call)", async () => {
    await runViewAuthorityChecks();
  });

  test("view-{docx,xlsx,pptx,pdf} selection_geometry uses real proportional/CJK shaping, sheet grid, shape bounds, and rotated PDF page", async () => {
    await runViewSelectionGeometryChecks();
  });

  test("XLSX wire & SDK enforce default open budget and per-call budget (maxNodes=1, maxOps=0 -> ResourceLimit)", async () => {
    const xml = (s: string) => enc.encode(s);
    const threeRowXlsx = makeZip([
      [
        "[Content_Types].xml",
        xml(
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/></Types>',
        ),
      ],
      [
        "_rels/.rels",
        xml(
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>',
        ),
      ],
      [
        "xl/workbook.xml",
        xml(
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="Sheet1" sheetId="1" r:id="rId1"/></sheets></workbook>',
        ),
      ],
      [
        "xl/_rels/workbook.xml.rels",
        xml(
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/></Relationships>',
        ),
      ],
      [
        "xl/worksheets/sheet1.xml",
        xml(
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData><row r="1"><c r="A1" t="inlineStr"><is><t>Alpha</t></is></c></row><row r="2"><c r="A2" t="inlineStr"><is><t>Beta</t></is></c></row><row r="3"><c r="A3" t="inlineStr"><is><t>Gamma</t></is></c></row></sheetData></worksheet>',
        ),
      ],
    ]);
    const wasm = loadWasm("xlsx.wasm");

    // 1. Default session budget { maxOps: 0 } set at openXlsx rejects both copyRange and setCellString,
    //    including when per-call budget is {}, partial { maxBytes }, or attempts to loosen { maxOps: 99 }.
    const sZero = await openXlsx(threeRowXlsx, {
      wasm,
      budget: { maxOps: 0 },
    });
    for (const budgetOpt of [
      undefined,
      {},
      { maxBytes: 10000 },
      { maxOps: 99 },
    ]) {
      expectWasmError(
        () =>
          sZero.copyRange(
            "Sheet1",
            "A1:A3",
            "Sheet1",
            "E1",
            budgetOpt ? { budget: budgetOpt } : undefined,
          ),
        "ResourceLimit",
      );
      expectWasmError(
        () =>
          sZero.setCellString(
            "Sheet1",
            "A1",
            "Blocked",
            budgetOpt ? { budget: budgetOpt } : undefined,
          ),
        "ResourceLimit",
      );
    }
    expect(sZero.getCell("Sheet1", "A1").value).toEqual({
      kind: "string",
      value: "Alpha",
    });
    expect(sZero.getCell("Sheet1", "E1").value).toEqual({ kind: "empty" });
    expect(sZero.isDirty).toBe(false);
    sZero.close();

    // 2. Tight open budget { maxNodes: 1 } rejects at XML parse open with ResourceLimit.
    let openErr: unknown;
    try {
      await openXlsx(threeRowXlsx, { wasm, budget: { maxNodes: 1 } });
    } catch (err) {
      openErr = err;
    }
    expect(openErr).toBeInstanceOf(WasmOfficeError);
    if (openErr instanceof WasmOfficeError) {
      expect(openErr.code).toBe("ResourceLimit");
    }

    // 3. Per-call budgets on copyRange ({ maxNodes: 1 }, { maxOps: 0 }) and setCellString ({ maxOps: 0 }).
    const s = await openXlsx(threeRowXlsx, { wasm });
    expectWasmError(
      () =>
        s.copyRange("Sheet1", "A1:A3", "Sheet1", "E1", {
          budget: { maxNodes: 1 },
        }),
      "ResourceLimit",
    );
    expectWasmError(
      () =>
        s.copyRange("Sheet1", "A1:A3", "Sheet1", "E1", {
          budget: { maxOps: 0 },
        }),
      "ResourceLimit",
    );
    expectWasmError(
      () =>
        s.setCellString("Sheet1", "B1", "Blocked", {
          budget: { maxOps: 0 },
        }),
      "ResourceLimit",
    );
    expect(s.getCell("Sheet1", "E1").value).toEqual({ kind: "empty" });
    expect(s.isDirty).toBe(false);

    // Exact-fit budget succeeds cleanly.
    s.copyRange("Sheet1", "A1:A3", "Sheet1", "E1", {
      budget: { maxOps: 1, maxNodes: 3, maxBytes: 28 },
    });
    expect(s.getCell("Sheet1", "E1").value).toEqual({
      kind: "string",
      value: "Alpha",
    });
    expect(s.getCell("Sheet1", "E2").value).toEqual({
      kind: "string",
      value: "Beta",
    });
    expect(s.getCell("Sheet1", "E3").value).toEqual({
      kind: "string",
      value: "Gamma",
    });
    s.close();
  });

  test("P1-05: DOCX, PPTX, and PDF enforce session budget inheritance across omitted, {}, partial, and tightening budgets", async () => {
    const budgetCases = [
      undefined,
      {},
      { maxBytes: 10000 },
      { maxOps: 99 },
    ] as const;

    // DOCX
    const d0 = await openDocx(makeDocxFixture(), {
      wasm: loadWasm("docx.wasm"),
      budget: { maxOps: 0 },
    });
    const d0Pid = d0.paragraphIds()[0]!;
    for (const budget of budgetCases) {
      expectWasmError(
        () =>
          d0.replaceParagraphText(
            d0Pid,
            "Blocked",
            budget ? { budget } : undefined,
          ),
        "ResourceLimit",
      );
    }
    d0.close();
    const d10 = await openDocx(makeDocxFixture(), {
      wasm: loadWasm("docx.wasm"),
      budget: { maxOps: 10 },
    });
    const d10Pid = d10.paragraphIds()[0]!;
    expectWasmError(
      () =>
        d10.replaceParagraphText(d10Pid, "Blocked", { budget: { maxOps: 0 } }),
      "ResourceLimit",
    );
    d10.replaceParagraphText(d10Pid, "Allowed", { budget: {} });
    d10.close();

    // PPTX
    const p0 = await openPptx(makePptxFixture(), {
      wasm: loadWasm("pptx.wasm"),
      budget: { maxOps: 0 },
    });
    const p0Sid = p0.slideShapes(0).slideId!;
    for (const budget of budgetCases) {
      expectWasmError(
        () =>
          p0.setShapeText(
            p0Sid,
            2,
            ["Blocked"],
            budget ? { budget } : undefined,
          ),
        "ResourceLimit",
      );
    }
    p0.close();
    const p10 = await openPptx(makePptxFixture(), {
      wasm: loadWasm("pptx.wasm"),
      budget: { maxOps: 10 },
    });
    const p10Sid = p10.slideShapes(0).slideId!;
    expectWasmError(
      () => p10.setShapeText(p10Sid, 2, ["Blocked"], { budget: { maxOps: 0 } }),
      "ResourceLimit",
    );
    p10.setShapeText(p10Sid, 2, ["Allowed"], { budget: {} });
    p10.close();

    // PDF (including applyRedactions)
    const pdfBytes = makeTwoPagePdfWithFormAndSecret();
    const f0 = await openPdf(pdfBytes, {
      wasm: loadWasm("pdf.wasm"),
      budget: { maxOps: 0 },
    });
    const f0Pid = f0.pageMeta(0).pageId;
    for (const budget of budgetCases) {
      expectWasmError(
        () => f0.rotatePage(f0Pid, 90, budget ? { budget } : undefined),
        "ResourceLimit",
      );
      expectWasmError(
        () =>
          f0.applyRedactions(
            [
              {
                kind: "textMarker",
                pageIndex: 0,
                secretText: "TOP_SECRET_TOKEN",
              },
            ],
            budget ? { budget } : undefined,
          ),
        "ResourceLimit",
      );
    }
    f0.close();
    const f10 = await openPdf(pdfBytes, {
      wasm: loadWasm("pdf.wasm"),
      budget: { maxOps: 10 },
    });
    const f10Pid = f10.pageMeta(0).pageId;
    expectWasmError(
      () => f10.rotatePage(f10Pid, 90, { budget: { maxOps: 0 } }),
      "ResourceLimit",
    );
    f10.rotatePage(f10Pid, 90, { budget: {} });
    f10.close();
  });
});
