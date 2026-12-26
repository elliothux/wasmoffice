import type {
  CollaborationMountRoom,
  Locale,
  Theme,
} from "@wasmoffice/ui/types";
import type { EditorResourceInput } from "@wasmoffice/wasm/assets";

export interface CollaborativeDemoOptions {
  readonly resources?: EditorResourceInput | undefined;
  readonly theme?: Theme | undefined;
  readonly locale?: Locale | undefined;
  readonly signal?: AbortSignal | undefined;
  readonly styleNonce?: string | undefined;
}

/** Resolve the standalone `collaboration.wasm` URL served alongside the web SDK demo. */
export function resolveCollaborationWasmUrl(
  base: URL = new URL("./", import.meta.url),
): URL {
  return new URL("collaboration.wasm", base);
}

/** Dynamically mount a collaborative editor without statically coupling non-collaboration bundles. */
export async function mountCollaborativeOfficeEditor(
  container: HTMLElement,
  room: CollaborationMountRoom,
  options: CollaborativeDemoOptions = {},
) {
  const { mountOfficeEditor } = await import("@wasmoffice/react");
  return mountOfficeEditor(container, {
    collaboration: room,
    ...(options.resources !== undefined
      ? { resources: options.resources }
      : {}),
    ...(options.theme !== undefined ? { theme: options.theme } : {}),
    ...(options.locale !== undefined ? { locale: options.locale } : {}),
    ...(options.signal !== undefined ? { signal: options.signal } : {}),
    ...(options.styleNonce !== undefined
      ? { styleNonce: options.styleNonce }
      : {}),
  });
}

/** Dynamically mount a strictly read-only collaborative viewer. */
export async function mountCollaborativeOfficeViewer(
  container: HTMLElement,
  room: CollaborationMountRoom,
  options: CollaborativeDemoOptions = {},
) {
  const { mountOfficeViewer } = await import("@wasmoffice/react");
  return mountOfficeViewer(container, {
    collaboration: room,
    ...(options.resources !== undefined
      ? { resources: options.resources }
      : {}),
    ...(options.theme !== undefined ? { theme: options.theme } : {}),
    ...(options.locale !== undefined ? { locale: options.locale } : {}),
    ...(options.signal !== undefined ? { signal: options.signal } : {}),
    ...(options.styleNonce !== undefined
      ? { styleNonce: options.styleNonce }
      : {}),
  });
}
