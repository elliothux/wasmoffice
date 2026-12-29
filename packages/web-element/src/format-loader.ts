import { adaptReactInstance, buildReactOptions } from "./adapter-helpers.js";
import type {
  ElementDocumentInput,
  ExternalImportNotice,
  MountAdapterOptions,
  MountedAdapter,
} from "./types.js";

const NATIVE_EXTENSIONS = new Set([".docx", ".xlsx", ".pptx", ".pdf"]);

function getDocumentNameForRouting(
  input: ElementDocumentInput,
): string | undefined {
  if (typeof File !== "undefined" && input instanceof File) return input.name;
  if (input instanceof Uint8Array) return undefined;
  if ("blank" in input && input.blank === true) return undefined;
  if ("name" in input && typeof input.name === "string") return input.name;
  if ("url" in input && typeof input.url === "string") {
    try {
      const parsed = new URL(input.url, "http://localhost");
      const segment = parsed.pathname.split("/").pop();
      return segment || undefined;
    } catch {
      return input.url;
    }
  }
  return undefined;
}

function hasNonNativeExtension(input: ElementDocumentInput): boolean {
  const name = getDocumentNameForRouting(input);
  if (!name) return false;
  const dot = name.lastIndexOf(".");
  if (dot <= 0) return false;
  return !NATIVE_EXTENSIONS.has(name.slice(dot).toLowerCase());
}

/**
 * Format-scoped dynamic loader.
 * Each branch delegates to a dedicated single-format loader module so bundlers
 * emit isolated chunks and download only the requested format.
 */
export async function mountFormatAdapter(
  options: MountAdapterOptions,
): Promise<MountedAdapter> {
  if (
    options.engineMode === "react" &&
    hasNonNativeExtension(options.document)
  ) {
    const mod = await import("@wasmoffice/react");
    let latestImportNotice: ExternalImportNotice | undefined;
    const baseOpts = buildReactOptions(options, options.format);
    const instance = await mod.mountOfficeEditor(options.container, {
      ...baseOpts,
      onImport: (notice) => {
        latestImportNotice = notice;
        options.onImport?.(notice);
      },
      ...(options.onCreateEditableCopy !== undefined
        ? { onCreateEditableCopy: options.onCreateEditableCopy }
        : {}),
      ...(options.showImportNotice !== undefined
        ? { showImportNotice: options.showImportNotice }
        : {}),
    });
    const adapted =
      instance.format === "docx"
        ? adaptReactInstance(instance)
        : instance.format === "xlsx"
          ? adaptReactInstance(instance)
          : instance.format === "pptx"
            ? adaptReactInstance(instance)
            : adaptReactInstance(instance);
    return {
      ...adapted,
      async open(doc, openOptions) {
        latestImportNotice = undefined;
        return adapted.open(doc, openOptions);
      },
      getImportNotice: () => latestImportNotice,
    };
  }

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
