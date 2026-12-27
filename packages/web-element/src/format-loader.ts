import type { MountAdapterOptions, MountedAdapter } from "./types.js";

/**
 * Format-scoped dynamic loader.
 * Each branch delegates to a dedicated single-format loader module so bundlers
 * emit isolated chunks and download only the requested format.
 */
export async function mountFormatAdapter(
  options: MountAdapterOptions,
): Promise<MountedAdapter> {
  switch (options.format) {
    case "docx": {
      const mod = await import("./loader-docx.js");
      return mod.mountDocxAdapter(options);
    }
    case "xlsx": {
      const mod = await import("./loader-xlsx.js");
      return mod.mountXlsxAdapter(options);
    }
    case "pptx": {
      const mod = await import("./loader-pptx.js");
      return mod.mountPptxAdapter(options);
    }
    case "pdf": {
      const mod = await import("./loader-pdf.js");
      return mod.mountPdfAdapter(options);
    }
  }
}
