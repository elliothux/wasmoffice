import {
  adaptHeadlessInstance,
  adaptReactInstance,
  buildHeadlessSharedOptions,
  buildReactOptions,
} from "./adapter-helpers.js";
import type { MountAdapterOptions, MountedAdapter } from "./types.js";

/** Format-isolated XLSX loader (imports only XLSX runtime modules). */
export async function mountXlsxAdapter(
  options: MountAdapterOptions,
): Promise<MountedAdapter> {
  if (options.engineMode === "react") {
    const mod = await import("@wasmoffice/react/xlsx");
    const instance = await mod.mountEditor(
      options.container,
      buildReactOptions(options, "xlsx"),
    );
    return adaptReactInstance(instance);
  }
  const { name, shared } = await buildHeadlessSharedOptions(options);
  const mod = await import("@wasmoffice/xlsx/web");
  const instance = await mod.mountWebEditor(options.container, shared);
  return adaptHeadlessInstance(
    "xlsx",
    options.container,
    instance,
    name,
    options,
  );
}
