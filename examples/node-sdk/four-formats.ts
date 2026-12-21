import { Docx, Pdf, Pptx, Xlsx } from "@wasmoffice/node";

export async function runFourFormatsDemo(outputDir: string): Promise<{
  docxText: string;
  xlsxSum: string;
  pptxSlides: number;
  pdfPages: number;
}> {
  // 1. DOCX: create, fill template, export PDF, save
  const doc = await Docx.create();
  let docxText = "";
  try {
    const flow = await doc.execute({ operation: "flow" });
    const first = flow.paragraphs[0];
    if (first) {
      await doc.execute({
        operation: "replaceRange",
        revision: doc.revision,
        selection: {
          anchor: { paragraph: first.id, offset: 0, affinity: "after" },
          focus: { paragraph: first.id, offset: 0, affinity: "after" },
        },
        text: "Hello {{name}}, order {{id}}!",
      });
    }
    await doc.fillTemplate({ name: "Elliot", id: "42" });
    docxText = await doc.extractText();
    await doc.exportPdf();
    await doc.save(`${outputDir}/demo.docx`, { overwrite: true });
  } finally {
    await doc.close();
  }

  // 2. XLSX: create, set literal cell & formula, recalculate, export PDF, save
  const book = await Xlsx.create();
  let xlsxSum = "";
  try {
    const sheets = await book.sheets();
    const sheet = sheets[0]!.id;
    await book.setCell(sheet, "A1", 10);
    await book.setCell(sheet, "A2", 32);
    await book.setFormula(sheet, "A3", "=SUM(A1:A2)");
    await book.recalculate();
    const cell = await book.getCell(sheet, "A3");
    xlsxSum = cell.display;
    await book.exportPdf();
    await book.save(`${outputDir}/demo.xlsx`, { overwrite: true });
  } finally {
    await book.close();
  }

  // 3. PPTX: create, inspect slides, export PDF, save
  const deck = await Pptx.create();
  let pptxSlides = 0;
  try {
    const slides = await deck.slides();
    pptxSlides = slides.length;
    await deck.exportPdf();
    await deck.save(`${outputDir}/demo.pptx`, { overwrite: true });
  } finally {
    await deck.close();
  }

  // 4. PDF: create, rotate page, inspect pages, save
  const pdf = await Pdf.create();
  let pdfPages = 0;
  try {
    await pdf.rotatePages([0], 90);
    const pages = await pdf.pages();
    pdfPages = pages.length;
    await pdf.save(`${outputDir}/demo.pdf`, { overwrite: true });
  } finally {
    await pdf.close();
  }

  return { docxText, xlsxSum, pptxSlides, pdfPages };
}
