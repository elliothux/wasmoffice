import type { EditorResources } from "@wasmoffice/ui/types";
import type { EditorFormat } from "@wasmoffice/web-core/editor-state";
import { loadEngine } from "@wasmoffice/wasm";
import { engineBuildId } from "@wasmoffice/wasm/engine-source";
import wasmUrl from "@wasmoffice/wasm/engine.wasm?url";
import { previewFonts } from "../web-sdk/fonts.js";

export async function previewResources(
  format: EditorFormat,
): Promise<EditorResources> {
  const engine = await loadEngine({
    url: new URL(wasmUrl, location.href),
    build: engineBuildId,
  });
  const worker =
    format === "docx"
      ? await import("@wasmoffice/docx/worker?worker&url")
      : format === "xlsx"
        ? await import("@wasmoffice/xlsx/worker?worker&url")
        : format === "pptx"
          ? await import("@wasmoffice/pptx/worker?worker&url")
          : await import("@wasmoffice/pdf/worker?worker&url");
  return {
    engine,
    workerUrl: new URL(worker.default, location.href),
    ...(await previewFonts([], {})),
  };
}
