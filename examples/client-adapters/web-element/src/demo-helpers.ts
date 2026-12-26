import {
  isEditorFormat,
  isEditorMode,
  isElementLocale,
  isElementTheme,
  isEngineMode,
  type EditorFormat,
  type EditorMode,
  type ElementLocale,
  type ElementTheme,
  type EngineMode,
  type SavedDocument,
} from "@wasmoffice/web-element";

export interface DemoQueryConfig {
  readonly format: EditorFormat;
  readonly engineMode: EngineMode;
  readonly theme: ElementTheme;
  readonly locale: ElementLocale;
  readonly mode: EditorMode;
  readonly assetsDirectory: string;
}

export function readDemoConfig(): DemoQueryConfig {
  const params = new URLSearchParams(window.location.search);
  const rawFormat = params.get("format") ?? "docx";
  const rawEngine = params.get("engine") ?? "react";
  const rawTheme = params.get("theme") ?? "light";
  const rawLocale = params.get("locale") ?? "en";
  const rawMode = params.get("mode") ?? "edit";
  const assetsDirectory =
    params.get("assets") ??
    new URL("../../web-sdk/dist/", window.location.href).href;
  return {
    format: isEditorFormat(rawFormat) ? rawFormat : "docx",
    engineMode: isEngineMode(rawEngine) ? rawEngine : "react",
    theme: isElementTheme(rawTheme) ? rawTheme : "light",
    locale: isElementLocale(rawLocale) ? rawLocale : "en",
    mode: isEditorMode(rawMode) ? rawMode : "edit",
    assetsDirectory,
  };
}

export function requireElement<T extends Element>(selector: string): T {
  const node = document.querySelector<T>(selector);
  if (!node) throw new Error(`Missing required element: ${selector}`);
  return node;
}

export function formatSnapshotSummary(
  snapshot:
    | {
        readonly documentId: string;
        readonly format: EditorFormat;
        readonly revision: number;
        readonly modified: boolean;
        readonly page: number;
        readonly pageCount: number;
      }
    | undefined,
): string {
  if (!snapshot) return "unmounted";
  return [
    `format=${snapshot.format}`,
    `doc=${snapshot.documentId.slice(0, 8)}`,
    `rev=${snapshot.revision}`,
    `modified=${String(snapshot.modified)}`,
    `page=${snapshot.page + 1}/${snapshot.pageCount}`,
  ].join(" ");
}

export function describeSavedDocument(saved: SavedDocument): string {
  return `Saved ${saved.name} (rev=${saved.revision}, bytes=${saved.bytes.byteLength})`;
}
