import { engineModule, instantiateEngine } from "@wasmoffice/wasm/loader";
import type { EngineHandle } from "@wasmoffice/wasm";
import { FoundationSession } from "./foundation.js";

export function instantiateDocx(module: WebAssembly.Module): FoundationSession {
  const { exports, context } = instantiateEngine(module, "docx");
  return new FoundationSession(exports, context);
}

export function openDocx(engine: EngineHandle): FoundationSession {
  return instantiateDocx(engineModule(engine));
}
