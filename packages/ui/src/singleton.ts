import { sdkVersion } from "@wasmoffice/wasm/engine-source";

const uiSingletonKey = Symbol.for("@wasmoffice/ui/singleton");
if (Reflect.get(globalThis, uiSingletonKey) !== undefined) {
  throw new Error(
    "Duplicate @wasmoffice/ui instance detected; @wasmoffice/ui must be loaded as a single shared peer dependency.",
  );
}
Reflect.set(globalThis, uiSingletonKey, sdkVersion);

export const uiSingletonVersion = sdkVersion;
