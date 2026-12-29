import {
  adaptHeadlessInstance,
  adaptReactInstance,
  buildHeadlessSharedOptions,
  buildReactOptions,
} from "./adapter-helpers.js";
import type { MountAdapterOptions, MountedAdapter } from "./types.js";

/** Format-isolated PPTX loader (imports only PPTX runtime modules). */
export async function mountPptxAdapter(
  options: MountAdapterOptions,
): Promise<MountedAdapter> {
  if (options.engineMode === "react") {
    const mod = await import("@wasmoffice/react/pptx");
    const instance = await mod.mountEditor(
      options.container,
      buildReactOptions(options, "pptx"),
    );
    return adaptReactInstance(instance);
  }
  const { name, shared } = await buildHeadlessSharedOptions(options);
  const mod = await import("@wasmoffice/pptx/web");
  const instance = await mod.mountWebEditor(options.container, shared);
  return adaptHeadlessInstance(
    "pptx",
    options.container,
    instance,
    name,
    options,
  );
}
