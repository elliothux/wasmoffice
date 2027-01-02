import type { WasmVelloWebHostConstructor } from "../../packages/web-core/src/index.js";

export default function initRaster(
  options?:
    | {
        readonly module_or_path?:
          string | URL | Request | Response | BufferSource;
      }
    | string
    | URL
    | Request
    | Response
    | BufferSource,
): Promise<unknown>;

export const VelloWebHost: WasmVelloWebHostConstructor;
