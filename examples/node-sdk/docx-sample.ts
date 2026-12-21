import { Docx } from "@wasmoffice/node";

export async function runDocxSample(
  inputPath = "input.docx",
  outputPath = "output.docx",
): Promise<void> {
  const doc = await Docx.open(inputPath);
  try {
    await doc.replaceAllText("{{name}}", "Elliot");
    await doc.save(outputPath);
  } finally {
    await doc.close();
  }
}
