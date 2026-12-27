import {
  adaptHeadlessInstance,
  adaptReactInstance,
  buildHeadlessSharedOptions,
  buildReactOptions,
} from "./adapter-helpers.js";
import type { MountAdapterOptions, MountedAdapter } from "./types.js";

/** Format-isolated PDF loader (imports only PDF runtime modules). */
export async function mountPdfAdapter(
  options: MountAdapterOptions,
): Promise<MountedAdapter> {
  if (options.engineMode === "react") {
    const mod = await import("@wasmoffice/react/pdf");
    const instance = await mod.mountEditor(
      options.container,
      buildReactOptions(options, "pdf"),
    );
    return adaptReactInstance(instance);
  }
  const { name, shared } = await buildHeadlessSharedOptions(options);
  const mod = await import("@wasmoffice/pdf/web");
  const instance = await mod.mountWebEditor(options.container, shared);
  return adaptHeadlessInstance(
    "pdf",
    options.container,
    instance,
    name,
    options,
  );
}
