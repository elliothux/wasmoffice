import type { EditorResources } from "@wasmoffice/ui/types";
import type { EditorFormat } from "@wasmoffice/web-core/editor-state";
import { loadDocumentAssets } from "@wasmoffice/wasm/assets";
import { previewFonts } from "../web-sdk/fonts.js";

export async function previewResources(
  format: EditorFormat,
): Promise<EditorResources> {
  const assets = await loadDocumentAssets(
    format,
    new URL(import.meta.env.BASE_URL, location.href),
  );
  return {
    ...assets,
    ...(await previewFonts([], {})),
  };
}
