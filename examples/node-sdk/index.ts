import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { openDocx } from "@wasmoffice/docx";
import { openPdf } from "@wasmoffice/pdf";
import { openPptx } from "@wasmoffice/pptx";
import { openOutputExporter } from "@wasmoffice/wasm";
import { openXlsx } from "@wasmoffice/xlsx";

const load = (f: string) =>
  new Uint8Array(
    readFileSync(fileURLToPath(import.meta.resolve(`@wasmoffice/wasm/${f}`))),
  );
const X = '<?xml version="1.0" encoding="UTF-8"?>';
const NS = "http://schemas.openxmlformats.org";
const CT = `${NS}/package/2006/content-types`;
const PR = `${NS}/package/2006/relationships`;
const R = `${NS}/officeDocument/2006/relationships`;
const OD = "application/vnd.openxmlformats-officedocument";
function zip(files: Record<string, string>): Uint8Array {
  const parts: Buffer[] = [];
  const dir: Buffer[] = [];
  let off = 0;
  for (const [k, v] of Object.entries(files)) {
    const nb = Buffer.from(k);
    const db = Buffer.from(v);
    let c = -1;
    for (const b of db) {
      c ^= b;
      for (let i = 0; i < 8; i += 1) c = (c >>> 1) ^ (c & 1 ? 0xedb88320 : 0);
    }
    const lh = Buffer.alloc(30 + nb.length);
    const ch = Buffer.alloc(46 + nb.length);
    for (const [buf, sig, vo, co] of [
      [lh, 0x04034b50, 4, 14],
      [ch, 0x02014b50, 6, 16],
    ] as const) {
      buf.writeUInt32LE(sig);
      buf.writeUInt16LE(20, 4);
      buf.writeUInt16LE(20, vo);
      buf.writeUInt32LE((c ^ -1) >>> 0, co);
      buf.writeUInt32LE(db.length, co + 4);
      buf.writeUInt32LE(db.length, co + 8);
      buf.writeUInt16LE(nb.length, co + 12);
    }
    ch.writeUInt32LE(off, 42);
    nb.copy(lh, 30);
    nb.copy(ch, 46);
    parts.push(lh, db);
    dir.push(ch);
    off += lh.length + db.length;
  }
  const eo = Buffer.alloc(22);
  eo.writeUInt32LE(0x06054b50);
  eo.writeUInt16LE(dir.length, 8);
  eo.writeUInt16LE(dir.length, 10);
  eo.writeUInt32LE(
    dir.reduce((n, b) => n + b.length, 0),
    12,
  );
  eo.writeUInt32LE(off, 16);
  return new Uint8Array(Buffer.concat([...parts, ...dir, eo]));
}
const docxIn = zip({
  "[Content_Types].xml": `${X}<Types xmlns="${CT}"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/word/document.xml" ContentType="${OD}.wordprocessingml.document.main+xml"/><Override PartName="/word/styles.xml" ContentType="${OD}.wordprocessingml.styles+xml"/></Types>`,
  "_rels/.rels": `${X}<Relationships xmlns="${PR}"><Relationship Id="rId1" Type="${R}/officeDocument" Target="word/document.xml"/></Relationships>`,
  "word/_rels/document.xml.rels": `${X}<Relationships xmlns="${PR}"><Relationship Id="rId1" Type="${R}/styles" Target="styles.xml"/></Relationships>`,
  "word/styles.xml": `${X}<w:styles xmlns:w="${NS}/wordprocessingml/2006/main"/>`,
  "word/document.xml": `${X}<w:document xmlns:w="${NS}/wordprocessingml/2006/main"><w:body><w:p><w:r><w:t>Hello SDK</w:t></w:r></w:p><w:sectPr/></w:body></w:document>`,
});
const xlsxIn = zip({
  "[Content_Types].xml": `${X}<Types xmlns="${CT}"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="${OD}.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="${OD}.spreadsheetml.worksheet+xml"/><Override PartName="/xl/sharedStrings.xml" ContentType="${OD}.spreadsheetml.sharedStrings+xml"/><Override PartName="/xl/styles.xml" ContentType="${OD}.spreadsheetml.styles+xml"/></Types>`,
  "_rels/.rels": `${X}<Relationships xmlns="${PR}"><Relationship Id="rId1" Type="${R}/officeDocument" Target="xl/workbook.xml"/></Relationships>`,
  "xl/workbook.xml": `${X}<workbook xmlns="${NS}/spreadsheetml/2006/main" xmlns:r="${R}"><sheets><sheet name="Sheet1" sheetId="1" r:id="rId1"/></sheets></workbook>`,
  "xl/_rels/workbook.xml.rels": `${X}<Relationships xmlns="${PR}"><Relationship Id="rId1" Type="${R}/worksheet" Target="worksheets/sheet1.xml"/><Relationship Id="rId2" Type="${R}/sharedStrings" Target="sharedStrings.xml"/><Relationship Id="rId3" Type="${R}/styles" Target="styles.xml"/></Relationships>`,
  "xl/sharedStrings.xml": `${X}<sst xmlns="${NS}/spreadsheetml/2006/main" count="0" uniqueCount="0"/>`,
  "xl/styles.xml": `${X}<styleSheet xmlns="${NS}/spreadsheetml/2006/main"><fonts count="1"><font><sz val="11"/></font></fonts><cellXfs count="1"><xf numFmtId="0" fontId="0"/></cellXfs></styleSheet>`,
  "xl/worksheets/sheet1.xml": `${X}<worksheet xmlns="${NS}/spreadsheetml/2006/main"><sheetData><row r="1"><c r="A1"><v>10</v></c></row></sheetData></worksheet>`,
});
const pptxIn = zip({
  "[Content_Types].xml": `${X}<Types xmlns="${CT}"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/ppt/presentation.xml" ContentType="${OD}.presentationml.presentation.main+xml"/><Override PartName="/ppt/theme/theme1.xml" ContentType="${OD}.theme+xml"/><Override PartName="/ppt/slides/slide1.xml" ContentType="${OD}.presentationml.slide+xml"/></Types>`,
  "_rels/.rels": `${X}<Relationships xmlns="${PR}"><Relationship Id="rId1" Type="${R}/officeDocument" Target="ppt/presentation.xml"/></Relationships>`,
  "ppt/presentation.xml": `${X}<p:presentation xmlns:p="${NS}/presentationml/2006/main" xmlns:r="${R}"><p:sldSz cx="9144000" cy="6858000"/><p:sldIdLst><p:sldId id="256" r:id="rId1"/></p:sldIdLst></p:presentation>`,
  "ppt/_rels/presentation.xml.rels": `${X}<Relationships xmlns="${PR}"><Relationship Id="rIdTheme1" Type="${R}/theme" Target="theme/theme1.xml"/><Relationship Id="rId1" Type="${R}/slide" Target="slides/slide1.xml"/></Relationships>`,
  "ppt/theme/theme1.xml": `${X}<a:theme xmlns:a="${NS}/drawingml/2006/main" name="Office"><a:themeElements><a:clrScheme name="Office"/><a:fontScheme name="Office"><a:majorFont><a:latin typeface="Calibri"/></a:majorFont><a:minorFont><a:latin typeface="Calibri"/></a:minorFont></a:fontScheme><a:fmtScheme name="Office"/></a:themeElements></a:theme>`,
  "ppt/slides/slide1.xml": `${X}<p:sld xmlns:p="${NS}/presentationml/2006/main" xmlns:a="${NS}/drawingml/2006/main" xmlns:r="${R}"><p:cSld><p:spTree><p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/><p:sp><p:nvSpPr><p:cNvPr id="2" name="Title"/><p:cNvSpPr txBox="1"/><p:nvPr/></p:nvSpPr><p:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="1000000" cy="500000"/></a:xfrm></p:spPr><p:txBody><a:bodyPr/><a:lstStyle/><a:p><a:r><a:t>Slide One</a:t></a:r></a:p></p:txBody></p:sp></p:spTree></p:cSld></p:sld>`,
  "ppt/slides/_rels/slide1.xml.rels": `${X}<Relationships xmlns="${PR}"/>`,
});
const p =
  "%PDF-1.4\n1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 612 792] >>\nendobj\n3 0 obj\n<< /Type /Page /Parent 2 0 R >>\nendobj\n";
const off = (n: number) =>
  `${String(p.indexOf(`${n} 0 obj`)).padStart(10, "0")} 00000 n \n`;
const pdfIn = new Uint8Array(
  Buffer.from(
    `${p}xref\n0 4\n0000000000 65535 f \n${off(1)}${off(2)}${off(3)}trailer\n<< /Size 4 /Root 1 0 R >>\nstartxref\n${p.length}\n%%EOF\n`,
  ),
);
const docx = await openDocx(docxIn, { wasm: load("docx.wasm") });
docx.replaceParagraphText(docx.paragraphIds()[0] ?? "1", "Edited DOCX");
const savedDocx = docx.save().bytes;
docx.close();
const xlsx = await openXlsx(xlsxIn, { wasm: load("xlsx.wasm") });
xlsx.setCellNumber("Sheet1", "A1", 42);
xlsx.recalculate();
const savedXlsx = xlsx.save().bytes;
xlsx.close();
const pptx = await openPptx(pptxIn, { wasm: load("pptx.wasm") });
const s = pptx.slideShapes(0);
pptx.setShapeText(s.slideId ?? "256", s.shapes[0]?.shapeId ?? 2, [
  "Edited PPTX",
]);
const savedPptx = pptx.save().bytes;
pptx.close();
const pdf = await openPdf(pdfIn, { wasm: load("pdf.wasm") });
pdf.rotatePage(pdf.pageMeta(0).pageId, 90);
const savedPdf = pdf.save().bytes;
pdf.close();
const out = await openOutputExporter("docx", savedDocx, {
  wasm: load("output-docx.wasm"),
});
const pdfOut = out.exportVectorPdf(undefined, {
  title: "Node SDK Example",
  compressStreams: false,
});
out.close();
if (
  !Buffer.from(pdfOut.pdfBytes).subarray(0, 8).toString().startsWith("%PDF-1.7")
)
  throw new Error("Expected vector PDF output");
console.log(
  JSON.stringify({
    docx: savedDocx.byteLength,
    xlsx: savedXlsx.byteLength,
    pptx: savedPptx.byteLength,
    pdf: savedPdf.byteLength,
    vectorPdf: pdfOut.pdfBytes.byteLength,
    textOps: pdfOut.metrics.textDrawOps,
  }),
);
