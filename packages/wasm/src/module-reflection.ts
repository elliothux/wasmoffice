/** Instances already instantiated asynchronously (e.g. main-thread Chromium >8 MiB or Safari 27.2 fallback). */
export const preparedInstances = new WeakMap<
  WebAssembly.Module,
  WebAssembly.Instance
>();

/**
 * Return `WebAssembly.Module.exports(module)`, or `undefined` when JavaScriptCore
 * (Safari 27.2) refuses to emit export descriptors for WasmGC/js-string modules.
 * Rethrows all other errors unchanged.
 */
export function tryModuleExports(
  module: WebAssembly.Module,
): WebAssembly.ModuleExportDescriptor[] | undefined {
  try {
    return WebAssembly.Module.exports(module);
  } catch (error) {
    if (
      error instanceof Error &&
      /unable to produce export descriptors/i.test(error.message)
    ) {
      return undefined;
    }
    throw error;
  }
}

/**
 * Return `WebAssembly.Module.imports(module)`, or `undefined` when JavaScriptCore
 * (Safari 27.2) refuses to emit import descriptors for WasmGC/js-string modules.
 * Rethrows all other errors unchanged.
 */
export function tryModuleImports(
  module: WebAssembly.Module,
): WebAssembly.ModuleImportDescriptor[] | undefined {
  try {
    return WebAssembly.Module.imports(module);
  } catch (error) {
    if (
      error instanceof Error &&
      /unable to produce import descriptors/i.test(error.message)
    ) {
      return undefined;
    }
    throw error;
  }
}
