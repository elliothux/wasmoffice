import {
  adaptHeadlessInstance,
  adaptReactInstance,
  buildHeadlessSharedOptions,
  buildReactOptions,
} from "./adapter-helpers.js";
import type { MountAdapterOptions, MountedAdapter } from "./types.js";

/** Format-isolated DOCX loader (imports only DOCX runtime modules). */
export async function mountDocxAdapter(
  options: MountAdapterOptions,
): Promise<MountedAdapter> {
  if (options.engineMode === "react") {
    const mod = await import("@wasmoffice/react/docx");
    const instance = await mod.mountEditor(
      options.container,
      buildReactOptions(options, "docx"),
    );
    return adaptReactInstance(instance);
  }
  const { name, shared } = await buildHeadlessSharedOptions(options);
  const mod = await import("@wasmoffice/docx/web");
  const instance = await mod.mountWebEditor(options.container, shared);
  return adaptHeadlessInstance(
    "docx",
    options.container,
    instance,
    name,
    options,
  );
}
