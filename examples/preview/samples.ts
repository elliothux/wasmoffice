import type { SurfaceFormat } from "../../packages/web-core/src/index.js";

const encoder = new TextEncoder();

function encodeUtf8(text: string): Uint8Array {
  return encoder.encode(text);
}

function crc32(bytes: Uint8Array): number {
  let crc = 0xffffffff;
  for (const byte of bytes) {
    crc ^= byte;
    for (let i = 0; i < 8; i += 1) {
      crc = (crc >>> 1) ^ (crc & 1 ? 0xedb88320 : 0);
    }
  }
  return (crc ^ 0xffffffff) >>> 0;
}

function makeStoredZip(
  entries: readonly (readonly [string, Uint8Array])[],
): Uint8Array {
  const locals: Uint8Array[] = [];
  const centrals: Uint8Array[] = [];
  let offset = 0;

  for (const [name, data] of entries) {
    const nameBytes = encodeUtf8(name);
    const sum = crc32(data);

    const local = new Uint8Array(30 + nameBytes.length);
    const lv = new DataView(local.buffer);
    lv.setUint32(0, 0x04034b50, true);
    lv.setUint16(4, 20, true);
    lv.setUint32(14, sum, true);
    lv.setUint32(18, data.length, true);
    lv.setUint32(22, data.length, true);
    lv.setUint16(26, nameBytes.length, true);
    local.set(nameBytes, 30);
    locals.push(local, data);

    const central = new Uint8Array(46 + nameBytes.length);
    const cv = new DataView(central.buffer);
    cv.setUint32(0, 0x02014b50, true);
    cv.setUint16(4, 20, true);
    cv.setUint16(6, 20, true);
    cv.setUint32(16, sum, true);
    cv.setUint32(20, data.length, true);
    cv.setUint32(24, data.length, true);
    cv.setUint16(28, nameBytes.length, true);
    cv.setUint32(42, offset, true);
    central.set(nameBytes, 46);
    centrals.push(central);

    offset += local.length + data.length;
  }

  let centralLength = 0;
  for (const chunk of centrals) {
    centralLength += chunk.length;
  }

  const eocd = new Uint8Array(22);
  const ev = new DataView(eocd.buffer);
  ev.setUint32(0, 0x06054b50, true);
  ev.setUint16(8, entries.length, true);
  ev.setUint16(10, entries.length, true);
  ev.setUint32(12, centralLength, true);
  ev.setUint32(16, offset, true);

  const out = new Uint8Array(offset + centralLength + eocd.length);
  let cursor = 0;
  for (const part of [...locals, ...centrals, eocd]) {
    out.set(part, cursor);
    cursor += part.length;
  }
  return out;
}

const XML_DECL = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>';
const NS_CT = "http://schemas.openxmlformats.org/package/2006/content-types";
const NS_PR = "http://schemas.openxmlformats.org/package/2006/relationships";
const NS_REL =
  "http://schemas.openxmlformats.org/officeDocument/2006/relationships";
const NS_W = "http://schemas.openxmlformats.org/wordprocessingml/2006/main";
const NS_S = "http://schemas.openxmlformats.org/spreadsheetml/2006/main";
const NS_P = "http://schemas.openxmlformats.org/presentationml/2006/main";
const NS_A = "http://schemas.openxmlformats.org/drawingml/2006/main";
const MIME_OD = "application/vnd.openxmlformats-officedocument";

export function createSampleDocx(): Uint8Array {
  return makeStoredZip([
    [
      "[Content_Types].xml",
      encodeUtf8(
        `${XML_DECL}<Types xmlns="${NS_CT}">` +
          '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>' +
          '<Default Extension="xml" ContentType="application/xml"/>' +
          `<Override PartName="/word/document.xml" ContentType="${MIME_OD}.wordprocessingml.document.main+xml"/>` +
          `<Override PartName="/word/styles.xml" ContentType="${MIME_OD}.wordprocessingml.styles+xml"/>` +
          "</Types>",
      ),
    ],
    [
      "_rels/.rels",
      encodeUtf8(
        `${XML_DECL}<Relationships xmlns="${NS_PR}">` +
          `<Relationship Id="rId1" Type="${NS_REL}/officeDocument" Target="word/document.xml"/>` +
          "</Relationships>",
      ),
    ],
    [
      "word/_rels/document.xml.rels",
      encodeUtf8(
        `${XML_DECL}<Relationships xmlns="${NS_PR}">` +
          `<Relationship Id="rId1" Type="${NS_REL}/styles" Target="styles.xml"/>` +
          "</Relationships>",
      ),
    ],
    [
      "word/styles.xml",
      encodeUtf8(
        `${XML_DECL}<w:styles xmlns:w="${NS_W}">` +
          '<w:style w:type="paragraph" w:styleId="Heading1"><w:name w:val="heading 1"/><w:rPr><w:b/><w:sz w:val="36"/></w:rPr></w:style>' +
          "</w:styles>",
      ),
    ],
    [
      "word/document.xml",
      encodeUtf8(
        `${XML_DECL}<w:document xmlns:w="${NS_W}"><w:body>` +
          '<w:p><w:pPr><w:pStyle w:val="Heading1"/></w:pPr><w:r><w:rPr><w:b/><w:sz w:val="36"/></w:rPr><w:t>WasmOffice SDK Browser Preview</w:t></w:r></w:p>' +
          "<w:p><w:r><w:t>Click any line to place the caret and type into view-docx.wasm.</w:t></w:r></w:p>" +
          "<w:p><w:r><w:t>IME input, Backspace, and Ctrl/Cmd+Z undo run incrementally.</w:t></w:r></w:p>" +
          "<w:p><w:r><w:t>Renders on Vello WebGL2 or CPU under strict browser CSP.</w:t></w:r></w:p>" +
          "<w:p><w:r><w:t>Use Save to download DOCX or Export PDF for vector output.</w:t></w:r></w:p>" +
          "<w:sectPr/></w:body></w:document>",
      ),
    ],
  ]);
}

export function createSampleXlsx(): Uint8Array {
  const sharedStrings = [
    "Item",
    "Amount",
    "Notes",
    "Compute",
    "Q1 Infra",
    "Storage",
    "Network",
    "Subtotal",
    "Live SUM",
    "With Tax (10%)",
    "Live Formula",
    "Region",
    "Units",
    "Price",
    "Total",
    "North",
    "South",
  ];
  const sstItems = sharedStrings.map((s) => `<si><t>${s}</t></si>`).join("");

  return makeStoredZip([
    [
      "[Content_Types].xml",
      encodeUtf8(
        `${XML_DECL}<Types xmlns="${NS_CT}">` +
          '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>' +
          '<Default Extension="xml" ContentType="application/xml"/>' +
          `<Override PartName="/xl/workbook.xml" ContentType="${MIME_OD}.spreadsheetml.sheet.main+xml"/>` +
          `<Override PartName="/xl/worksheets/sheet1.xml" ContentType="${MIME_OD}.spreadsheetml.worksheet+xml"/>` +
          `<Override PartName="/xl/worksheets/sheet2.xml" ContentType="${MIME_OD}.spreadsheetml.worksheet+xml"/>` +
          `<Override PartName="/xl/sharedStrings.xml" ContentType="${MIME_OD}.spreadsheetml.sharedStrings+xml"/>` +
          `<Override PartName="/xl/styles.xml" ContentType="${MIME_OD}.spreadsheetml.styles+xml"/>` +
          "</Types>",
      ),
    ],
    [
      "_rels/.rels",
      encodeUtf8(
        `${XML_DECL}<Relationships xmlns="${NS_PR}">` +
          `<Relationship Id="rId1" Type="${NS_REL}/officeDocument" Target="xl/workbook.xml"/>` +
          "</Relationships>",
      ),
    ],
    [
      "xl/workbook.xml",
      encodeUtf8(
        `${XML_DECL}<workbook xmlns="${NS_S}" xmlns:r="${NS_REL}"><sheets>` +
          '<sheet name="Summary" sheetId="1" r:id="rId1"/>' +
          '<sheet name="Data" sheetId="2" r:id="rId2"/>' +
          "</sheets></workbook>",
      ),
    ],
    [
      "xl/_rels/workbook.xml.rels",
      encodeUtf8(
        `${XML_DECL}<Relationships xmlns="${NS_PR}">` +
          `<Relationship Id="rId1" Type="${NS_REL}/worksheet" Target="worksheets/sheet1.xml"/>` +
          `<Relationship Id="rId2" Type="${NS_REL}/worksheet" Target="worksheets/sheet2.xml"/>` +
          `<Relationship Id="rId3" Type="${NS_REL}/sharedStrings" Target="sharedStrings.xml"/>` +
          `<Relationship Id="rId4" Type="${NS_REL}/styles" Target="styles.xml"/>` +
          "</Relationships>",
      ),
    ],
    [
      "xl/sharedStrings.xml",
      encodeUtf8(
        `${XML_DECL}<sst xmlns="${NS_S}" count="${sharedStrings.length}" uniqueCount="${sharedStrings.length}">${sstItems}</sst>`,
      ),
    ],
    [
      "xl/styles.xml",
      encodeUtf8(
        `${XML_DECL}<styleSheet xmlns="${NS_S}">` +
          '<fonts count="1"><font><sz val="11"/></font></fonts>' +
          '<cellXfs count="1"><xf numFmtId="0" fontId="0"/></cellXfs>' +
          "</styleSheet>",
      ),
    ],
    [
      "xl/worksheets/sheet1.xml",
      encodeUtf8(
        `${XML_DECL}<worksheet xmlns="${NS_S}"><dimension ref="A1:C6"/><sheetData>` +
          '<row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" t="s"><v>1</v></c><c r="C1" t="s"><v>2</v></c></row>' +
          '<row r="2"><c r="A2" t="s"><v>3</v></c><c r="B2"><v>120</v></c><c r="C2" t="s"><v>4</v></c></row>' +
          '<row r="3"><c r="A3" t="s"><v>5</v></c><c r="B3"><v>85</v></c><c r="C3" t="s"><v>4</v></c></row>' +
          '<row r="4"><c r="A4" t="s"><v>6</v></c><c r="B4"><v>45</v></c><c r="C4" t="s"><v>4</v></c></row>' +
          '<row r="5"><c r="A5" t="s"><v>7</v></c><c r="B5"><f>SUM(B2:B4)</f><v>250</v></c><c r="C5" t="s"><v>8</v></c></row>' +
          '<row r="6"><c r="A6" t="s"><v>9</v></c><c r="B6"><f>B5*1.1</f><v>275</v></c><c r="C6" t="s"><v>10</v></c></row>' +
          "</sheetData></worksheet>",
      ),
    ],
    [
      "xl/worksheets/sheet2.xml",
      encodeUtf8(
        `${XML_DECL}<worksheet xmlns="${NS_S}"><dimension ref="A1:D4"/><sheetData>` +
          '<row r="1"><c r="A1" t="s"><v>11</v></c><c r="B1" t="s"><v>12</v></c><c r="C1" t="s"><v>13</v></c><c r="D1" t="s"><v>14</v></c></row>' +
          '<row r="2"><c r="A2" t="s"><v>15</v></c><c r="B2"><v>14</v></c><c r="C2"><v>25</v></c><c r="D2"><f>B2*C2</f><v>350</v></c></row>' +
          '<row r="3"><c r="A3" t="s"><v>16</v></c><c r="B3"><v>19</v></c><c r="C3"><v>25</v></c><c r="D3"><f>B3*C3</f><v>475</v></c></row>' +
          '<row r="4"><c r="A4" t="s"><v>14</v></c><c r="B4"><f>SUM(B2:B3)</f><v>33</v></c><c r="D4"><f>SUM(D2:D3)</f><v>825</v></c></row>' +
          "</sheetData></worksheet>",
      ),
    ],
  ]);
}

function makeSlideXml(title: string, bodyLines: readonly string[]): Uint8Array {
  const bodyParas = bodyLines
    .map((line) => `<a:p><a:r><a:t>${line}</a:t></a:r></a:p>`)
    .join("");
  return encodeUtf8(
    `${XML_DECL}<p:sld xmlns:p="${NS_P}" xmlns:a="${NS_A}" xmlns:r="${NS_REL}"><p:cSld><p:spTree>` +
      '<p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/>' +
      '<p:sp><p:nvSpPr><p:cNvPr id="2" name="Title"/><p:cNvSpPr txBox="1"/><p:nvPr/></p:nvSpPr>' +
      '<p:spPr><a:xfrm><a:off x="457200" y="457200"/><a:ext cx="8229600" cy="1143000"/></a:xfrm></p:spPr>' +
      `<p:txBody><a:bodyPr/><a:lstStyle/><a:p><a:r><a:t>${title}</a:t></a:r></a:p></p:txBody></p:sp>` +
      '<p:sp><p:nvSpPr><p:cNvPr id="3" name="Body"/><p:cNvSpPr txBox="1"/><p:nvPr/></p:nvSpPr>' +
      '<p:spPr><a:xfrm><a:off x="457200" y="1828800"/><a:ext cx="8229600" cy="3657600"/></a:xfrm></p:spPr>' +
      `<p:txBody><a:bodyPr/><a:lstStyle/>${bodyParas}</p:txBody></p:sp>` +
      "</p:spTree></p:cSld></p:sld>",
  );
}

export function createSamplePptx(): Uint8Array {
  const slideRels = encodeUtf8(
    `${XML_DECL}<Relationships xmlns="${NS_PR}">` +
      `<Relationship Id="rIdLayout1" Type="${NS_REL}/slideLayout" Target="../slideLayouts/slideLayout1.xml"/>` +
      "</Relationships>",
  );

  return makeStoredZip([
    [
      "[Content_Types].xml",
      encodeUtf8(
        `${XML_DECL}<Types xmlns="${NS_CT}">` +
          '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>' +
          '<Default Extension="xml" ContentType="application/xml"/>' +
          `<Override PartName="/ppt/presentation.xml" ContentType="${MIME_OD}.presentationml.presentation.main+xml"/>` +
          `<Override PartName="/ppt/theme/theme1.xml" ContentType="${MIME_OD}.theme+xml"/>` +
          `<Override PartName="/ppt/slideMasters/slideMaster1.xml" ContentType="${MIME_OD}.presentationml.slideMaster+xml"/>` +
          `<Override PartName="/ppt/slideLayouts/slideLayout1.xml" ContentType="${MIME_OD}.presentationml.slideLayout+xml"/>` +
          `<Override PartName="/ppt/slides/slide1.xml" ContentType="${MIME_OD}.presentationml.slide+xml"/>` +
          `<Override PartName="/ppt/slides/slide2.xml" ContentType="${MIME_OD}.presentationml.slide+xml"/>` +
          "</Types>",
      ),
    ],
    [
      "_rels/.rels",
      encodeUtf8(
        `${XML_DECL}<Relationships xmlns="${NS_PR}">` +
          `<Relationship Id="rId1" Type="${NS_REL}/officeDocument" Target="ppt/presentation.xml"/>` +
          "</Relationships>",
      ),
    ],
    [
      "ppt/presentation.xml",
      encodeUtf8(
        `${XML_DECL}<p:presentation xmlns:p="${NS_P}" xmlns:r="${NS_REL}">` +
          '<p:sldMasterIdLst><p:sldMasterId id="2147483648" r:id="rIdMaster1"/></p:sldMasterIdLst>' +
          '<p:sldSz cx="9144000" cy="6858000"/>' +
          '<p:sldIdLst><p:sldId id="256" r:id="rId1"/><p:sldId id="257" r:id="rId2"/></p:sldIdLst>' +
          "</p:presentation>",
      ),
    ],
    [
      "ppt/_rels/presentation.xml.rels",
      encodeUtf8(
        `${XML_DECL}<Relationships xmlns="${NS_PR}">` +
          `<Relationship Id="rIdTheme1" Type="${NS_REL}/theme" Target="theme/theme1.xml"/>` +
          `<Relationship Id="rIdMaster1" Type="${NS_REL}/slideMaster" Target="slideMasters/slideMaster1.xml"/>` +
          `<Relationship Id="rId1" Type="${NS_REL}/slide" Target="slides/slide1.xml"/>` +
          `<Relationship Id="rId2" Type="${NS_REL}/slide" Target="slides/slide2.xml"/>` +
          "</Relationships>",
      ),
    ],
    [
      "ppt/theme/theme1.xml",
      encodeUtf8(
        `${XML_DECL}<a:theme xmlns:a="${NS_A}" name="Office Theme"><a:themeElements>` +
          '<a:clrScheme name="Office"><a:accent1><a:srgbClr val="2563EB"/></a:accent1></a:clrScheme>' +
          '<a:fontScheme name="Office"><a:majorFont><a:latin typeface="Arial"/></a:majorFont><a:minorFont><a:latin typeface="Arial"/></a:minorFont></a:fontScheme>' +
          '<a:fmtScheme name="Office"/></a:themeElements></a:theme>',
      ),
    ],
    [
      "ppt/slideMasters/slideMaster1.xml",
      encodeUtf8(
        `${XML_DECL}<p:sldMaster xmlns:p="${NS_P}" xmlns:a="${NS_A}" xmlns:r="${NS_REL}">` +
          '<p:cSld><p:spTree><p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/></p:spTree></p:cSld>' +
          '<p:sldLayoutIdLst><p:sldLayoutId id="2147483649" r:id="rIdLayout1"/></p:sldLayoutIdLst></p:sldMaster>',
      ),
    ],
    [
      "ppt/slideMasters/_rels/slideMaster1.xml.rels",
      encodeUtf8(
        `${XML_DECL}<Relationships xmlns="${NS_PR}">` +
          `<Relationship Id="rIdLayout1" Type="${NS_REL}/slideLayout" Target="../slideLayouts/slideLayout1.xml"/>` +
          `<Relationship Id="rIdTheme1" Type="${NS_REL}/theme" Target="../theme/theme1.xml"/>` +
          "</Relationships>",
      ),
    ],
    [
      "ppt/slideLayouts/slideLayout1.xml",
      encodeUtf8(
        `${XML_DECL}<p:sldLayout xmlns:p="${NS_P}" xmlns:a="${NS_A}" type="blank">` +
          '<p:cSld name="Blank"><p:spTree><p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/></p:spTree></p:cSld></p:sldLayout>',
      ),
    ],
    [
      "ppt/slideLayouts/_rels/slideLayout1.xml.rels",
      encodeUtf8(
        `${XML_DECL}<Relationships xmlns="${NS_PR}">` +
          `<Relationship Id="rIdMaster1" Type="${NS_REL}/slideMaster" Target="../slideMasters/slideMaster1.xml"/>` +
          "</Relationships>",
      ),
    ],
    [
      "ppt/slides/slide1.xml",
      makeSlideXml("WasmOffice PPTX Preview", [
        "Direct WasmGC slide projection rendered on Vello WebGL2 / CPU.",
        "Use the context bar above to switch slides, edit shape text, or add and delete slides.",
      ]),
    ],
    ["ppt/slides/_rels/slide1.xml.rels", slideRels],
    [
      "ppt/slides/slide2.xml",
      makeSlideXml("Architecture Highlights", [
        "Single-authority MoonBit engine compiled to isolated format Wasm artifacts.",
        "Zero external browser dependencies and strict Content-Security-Policy.",
        "Save modified PPTX packages or export Vector PDF directly in the browser.",
      ]),
    ],
    ["ppt/slides/_rels/slide2.xml.rels", slideRels],
  ]);
}

export function createSamplePdf(): Uint8Array {
  const page1Stream = [
    "0.11 0.31 0.85 rg 48 696 516 54 re f",
    "0.93 0.96 1.0 rg 48 530 516 140 re f",
    "0.80 0.86 0.94 RG 1 w 48 530 516 140 re S",
    "0.11 0.31 0.85 rg 64 468 150 36 re f",
    "0.05 0.58 0.53 rg 232 468 150 36 re f",
    "0.85 0.47 0.02 rg 400 468 150 36 re f",
    "BT 1 1 1 rg /F1 20 Tf 64 716 Td (WasmOffice PDF Vector Preview) Tj ET",
    "BT 0.06 0.09 0.16 rg /F1 14 Tf 64 640 Td (Page 1 of 2 - Crisp Vector Shapes and Text) Tj ET",
    "BT 0.20 0.25 0.33 rg /F1 11 Tf 64 612 Td (Rendered by view-pdf.wasm through WOSC v2 and Vello WebGL2/CPU.) Tj ET",
    "BT 0.20 0.25 0.33 rg /F1 11 Tf 64 590 Td (Try navigating to Page 2, rotating 90 degrees, undoing, or saving.) Tj ET",
    "BT 0.20 0.25 0.33 rg /F1 11 Tf 64 568 Td (Drop any local .pdf file onto the canvas to inspect it in-process.) Tj ET",
    "BT 1 1 1 rg /F1 11 Tf 82 482 Td (Vello Vector) Tj ET",
    "BT 1 1 1 rg /F1 11 Tf 256 482 Td (Strict CSP) Tj ET",
    "BT 1 1 1 rg /F1 11 Tf 428 482 Td (In-Memory) Tj ET",
  ].join("\n");

  const page2Stream = [
    "0.06 0.09 0.16 rg 48 696 516 54 re f",
    "0.95 0.96 0.98 rg 48 450 516 220 re f",
    "0.80 0.84 0.88 RG 1 w 48 450 516 220 re S",
    "0.15 0.39 0.92 rg 72 486 90 120 re f",
    "0.08 0.64 0.56 rg 192 486 90 156 re f",
    "0.92 0.35 0.05 rg 312 486 90 92 re f",
    "0.49 0.23 0.93 rg 432 486 90 142 re f",
    "BT 1 1 1 rg /F1 20 Tf 64 716 Td (Page 2 - Rotation and Multi-Page Demo) Tj ET",
    "BT 0.06 0.09 0.16 rg /F1 13 Tf 64 646 Td (Quarterly Vector Bar Chart Sample) Tj ET",
    "BT 0.20 0.25 0.33 rg /F1 11 Tf 96 464 Td (Q1) Tj ET",
    "BT 0.20 0.25 0.33 rg /F1 11 Tf 216 464 Td (Q2) Tj ET",
    "BT 0.20 0.25 0.33 rg /F1 11 Tf 336 464 Td (Q3) Tj ET",
    "BT 0.20 0.25 0.33 rg /F1 11 Tf 456 464 Td (Q4) Tj ET",
  ].join("\n");

  const p1Len = encodeUtf8(page1Stream).byteLength;
  const p2Len = encodeUtf8(page2Stream).byteLength;
  const objects = [
    "<< /Type /Catalog /Pages 2 0 R >>",
    "<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 /MediaBox [0 0 612 792] >>",
    "<< /Type /Page /Parent 2 0 R /Resources << /Font << /F1 7 0 R >> >> /Contents 5 0 R >>",
    "<< /Type /Page /Parent 2 0 R /Resources << /Font << /F1 7 0 R >> >> /Contents 6 0 R >>",
    `<< /Length ${p1Len} >>\nstream\n${page1Stream}\nendstream`,
    `<< /Length ${p2Len} >>\nstream\n${page2Stream}\nendstream`,
    "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>",
  ];

  let out = "%PDF-1.4\n";
  const offsets: number[] = [];
  for (let i = 0; i < objects.length; i += 1) {
    offsets.push(encodeUtf8(out).byteLength);
    out += `${i + 1} 0 obj\n${objects[i]}\nendobj\n`;
  }
  const xrefOffset = encodeUtf8(out).byteLength;
  out += `xref\n0 ${objects.length + 1}\n0000000000 65535 f \n`;
  for (const off of offsets) {
    out += `${String(off).padStart(10, "0")} 00000 n \n`;
  }
  out += `trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\nstartxref\n${xrefOffset}\n%%EOF\n`;
  return encodeUtf8(out);
}

export function createSampleDocument(format: SurfaceFormat): {
  readonly filename: string;
  readonly bytes: Uint8Array;
} {
  switch (format) {
    case "docx":
      return { filename: "sample.docx", bytes: createSampleDocx() };
    case "xlsx":
      return { filename: "sample.xlsx", bytes: createSampleXlsx() };
    case "pptx":
      return { filename: "sample.pptx", bytes: createSamplePptx() };
    case "pdf":
      return { filename: "sample.pdf", bytes: createSamplePdf() };
  }
}
