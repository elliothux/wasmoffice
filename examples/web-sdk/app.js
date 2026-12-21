import { loadDocumentAssets } from "@wasmoffice/wasm/assets";
import { loadSampleDocument } from "./sample.js";

export { loadDocumentAssets };

export async function mountEditor(container, options) {
  const { format } = options;
  const module =
    format === "docx"
      ? await import("@wasmoffice/react/docx")
      : format === "xlsx"
        ? await import("@wasmoffice/react/xlsx")
        : format === "pptx"
          ? await import("@wasmoffice/react/pptx")
          : format === "pdf"
            ? await import("@wasmoffice/react/pdf")
            : undefined;
  if (!module) throw new Error("Unknown document format");
  return module.mountEditor(container, options);
}
import { previewFonts } from "./fonts.js";

const form = document.querySelector("#open-form");
const status = document.querySelector("#host-status");
const buttons = form.querySelectorAll("button");
const styleNonce = document.querySelector("#example-script")?.nonce;
let mounted;

form.addEventListener("submit", async (event) => {
  event.preventDefault();
  buttons.forEach((button) => (button.disabled = true));
  try {
    const file =
      event.submitter?.id === "open-sample"
        ? await loadSampleDocument()
        : document.querySelector("#document").files[0];
    if (!file) return;
    const extension = file.name.split(".").at(-1).toLowerCase();
    const format = ["csv", "tsv"].includes(extension) ? "xlsx" : extension;
    if (!["docx", "xlsx", "pptx", "pdf"].includes(format))
      throw new Error("Choose DOCX, XLSX, CSV, TSV, PPTX or PDF");
    const overrides = JSON.parse(document.querySelector("#profile").value);
    if (
      !overrides ||
      Array.isArray(overrides) ||
      typeof overrides !== "object" ||
      Object.values(overrides).some((value) => typeof value !== "string")
    )
      throw new Error("Font profile must be an object of string values");
    const directory = document.querySelector("#host-save").checked
      ? await window.showDirectoryPicker({ mode: "readwrite" })
      : undefined;
    const { fonts, profile } = await previewFonts(
      document.querySelector("#fonts").files,
      overrides,
    );
    // Bundled substitutes are host resources; document font declarations remain unchanged.
    const assets = await loadDocumentAssets(
      format,
      new URL("./", import.meta.url),
    );
    if (mounted && !(await mounted.close())) return;
    mounted = undefined;
    mounted = await mountEditor(document.querySelector("#editor"), {
      format,
      document:
        extension === "csv" || extension === "tsv"
          ? {
              name: file.name,
              bytes: new Uint8Array(await file.arrayBuffer()),
            }
          : file,
      resources: { ...assets, fonts, profile },
      ...(styleNonce ? { styleNonce } : {}),
      locale: "en-US",
      ...(directory
        ? {
            onSave: async (output) => {
              const handle = await directory.getFileHandle(output.name, {
                create: true,
              });
              const stream = await handle.createWritable();
              try {
                if (output.stream) {
                  const reader = output.stream.getReader();
                  for (;;) {
                    const next = await reader.read();
                    if (next.done) break;
                    await stream.write(next.value);
                  }
                } else await stream.write(output.blob ?? output.bytes);
                await stream.close();
              } catch (error) {
                await stream.abort().catch(() => {});
                throw error;
              }
              status.textContent = `Host saved ${output.name}`;
            },
          }
        : {}),
    });
    status.textContent = directory
      ? "The host confirms saves after closing the file stream."
      : "Saves generate browser downloads.";
  } catch (error) {
    status.textContent = error instanceof Error ? error.message : String(error);
  } finally {
    buttons.forEach((button) => (button.disabled = false));
  }
});

document.querySelector("#close").addEventListener("click", async () => {
  try {
    if (mounted && (await mounted.close())) {
      mounted = undefined;
      status.textContent = "Closed";
    }
  } catch (error) {
    status.textContent = String(error);
  }
});
