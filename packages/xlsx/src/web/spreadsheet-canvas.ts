import { CanvasSurface } from "@open-document/web-core/canvas-surface";
import { closeSurfaceBitmaps } from "@open-document/web-core/image";
import type { XlsxBitmaps } from "../core/xlsx-media.js";
import type { XlsxViewport } from "../core/xlsx-grid.js";
import type { XlsxQuery } from "../core/xlsx-query.js";
import type { XlsxClient } from "./xlsx.js";

/** Keeps decoded worksheet resources with the existing Canvas surface. */
export class SpreadsheetCanvas extends CanvasSurface {
  private readonly zoomOverrides = new Map<
    string,
    { zoom: number; limited: boolean }
  >();

  sheetZoom(query: XlsxQuery): number {
    return (
      this.zoomOverrides.get(query.sheet)?.zoom ?? query.view.zoomScale / 100
    );
  }

  setSheetZoom(query: XlsxQuery, zoom: number): void {
    if (zoom === query.view.zoomScale / 100)
      this.zoomOverrides.delete(query.sheet);
    else this.zoomOverrides.set(query.sheet, { zoom, limited: false });
  }

  async drawSheet(
    client: XlsxClient,
    query: XlsxQuery,
    layout: XlsxViewport,
    zoom: number,
  ): Promise<number> {
    const scale = await this.drawRetained(client, layout, 0, zoom);
    if (zoom !== this.sheetZoom(query)) {
      this.zoomOverrides.set(query.sheet, { zoom, limited: true });
    }
    if (this.zoomOverrides.get(query.sheet)?.limited) {
      layout.diagnostics.push(
        "Zoom increased to fit the worksheet rendering limit",
      );
    }
    return scale;
  }

  private prepared: { client: XlsxClient; key: string } | undefined;
  constructor(private readonly mode: "screen" | "print" = "screen") {
    super();
  }

  knownPictures(scale?: number): [string, string][] {
    return scale === undefined || this.hasImageScale(scale)
      ? [...this.imageKeys]
      : [];
  }

  usePictures(
    result: XlsxBitmaps,
    signal?: AbortSignal,
    retain = false,
    scale?: number,
  ): void {
    if (signal?.aborted) {
      closeSurfaceBitmaps(result.bitmaps);
      signal.throwIfAborted();
    }
    const existing = retain ? this.knownImages() : [];
    this.adoptBitmaps(
      result.bitmaps,
      [...existing, ...result.identities.map(([, identity]) => identity)],
      scale,
    );
    if (!retain) this.imageKeys.clear();
    if (!retain) this.pictureDiagnostics = result.diagnostics ?? [];
    for (const [key, identity] of result.identities)
      this.imageKeys.set(key, identity);
  }
  pictureDiagnostics: readonly string[] = [];

  async addPicture(
    client: XlsxClient,
    revision: number,
    bytes: Uint8Array,
    signal?: AbortSignal,
  ): Promise<void> {
    this.usePictures(
      await client.preparePictures(
        {
          operation: "prepareXlsxUpload",
          revision,
          bytes,
        },
        signal,
      ),
      signal,
      true,
    );
  }

  carryForward(
    client: XlsxClient,
    fromRevision: number,
    toRevision: number,
    sheets: string[],
    profile: Record<string, string>,
  ): void {
    const fromKey = JSON.stringify([fromRevision, sheets, profile]);
    if (this.prepared?.client === client && this.prepared.key === fromKey) {
      this.prepared = {
        client,
        key: JSON.stringify([toRevision, sheets, profile]),
      };
    }
  }

  async prepare(
    client: XlsxClient,
    revision: number,
    sheets: string[],
    profile: Record<string, string>,
    signal?: AbortSignal,
    zoom = 1,
  ): Promise<void> {
    signal?.throwIfAborted();
    const imageScale = (zoom * 96 * window.devicePixelRatio) / 72;
    const key = JSON.stringify([revision, sheets, profile]);
    if (
      this.prepared?.client === client &&
      this.prepared.key === key &&
      this.hasImageScale(imageScale)
    )
      return;
    this.prepared = undefined;
    const result = await (sheets.length
      ? client.preparePictures(
          {
            operation: "prepareXlsxPictures",
            revision,
            sheets,
            profile,
            known: this.knownPictures(imageScale),
            print: this.mode === "print",
            imageScale,
          },
          signal,
        )
      : { identities: [], bitmaps: [] });
    this.usePictures(result, signal, false, imageScale);
    this.prepared = { client, key };
  }
}
