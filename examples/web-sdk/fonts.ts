import { DocumentError } from "@wasmoffice/wasm";

export async function previewFonts(
  files: Iterable<File>,
): Promise<
  readonly { readonly identity: string; readonly bytes: Uint8Array }[]
> {
  const fonts: { identity: string; bytes: Uint8Array }[] = [];
  for (const file of files) {
    try {
      fonts.push({
        identity: file.name.replace(/\.[^.]*$/, ""),
        bytes: new Uint8Array(await file.arrayBuffer()),
      });
    } catch (cause) {
      throw new DocumentError(
        "font-load",
        `Cannot load user font ${file.name}: ${cause instanceof Error ? cause.message : String(cause)}`,
        "",
        -1,
        "font",
        { cause },
      );
    }
  }
  return fonts;
}
