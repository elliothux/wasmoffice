import { sdkVersion } from "@wasmoffice/wasm/engine-source";

const uiSingletonKey = Symbol.for("@wasmoffice/ui/singleton");
const globalRecord = globalThis as Record<PropertyKey, unknown>;
if (globalRecord[uiSingletonKey] !== undefined) {
  throw new Error(
    "Duplicate @wasmoffice/ui instance detected; @wasmoffice/ui must be loaded as a single shared peer dependency.",
  );
}
globalRecord[uiSingletonKey] = sdkVersion;

export const uiSingletonVersion = sdkVersion;
