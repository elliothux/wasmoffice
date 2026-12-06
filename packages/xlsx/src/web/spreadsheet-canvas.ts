import { CanvasSurface } from "@open-document/web-core/canvas-surface";
import { materializeImage } from "@open-document/web-core/image";
import type { ImagePreparation } from "@open-document/wasm/abi/drawing";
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

  drawSheet(query: XlsxQuery, layout: XlsxViewport, zoom: number): number {
    const scale = this.draw(layout, 0, zoom);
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

  private async add(
    client: XlsxClient,
    revision: number,
    key: string,
    image: ImagePreparation,
    signal?: AbortSignal,
    registerPixels = false,
  ): Promise<void> {
    const { bitmap, rgba } = await materializeImage(image, signal);
    let identity: string;
    try {
      identity =
        image.kind === "rgba" && !registerPixels
          ? image.key
          : await client.execute({
              operation: "imageXlsx",
              revision,
              key,
              width: bitmap.width,
              height: bitmap.height,
              bytes: rgba,
            });
      signal?.throwIfAborted();
    } catch (error) {
      bitmap.close();
      throw error;
    }
    this.cacheImage(identity, bitmap, this.mode === "print" ? rgba : undefined);
    this.imageKeys.set(key, identity);
  }

  async addPicture(
    client: XlsxClient,
    revision: number,
    bytes: Uint8Array,
    signal?: AbortSignal,
  ): Promise<void> {
    const resource = await client.execute({
      operation: "pictureResourceXlsx",
      revision,
      bytes,
      preparePixels: true,
    });
    await this.add(
      client,
      revision,
      resource.key,
      resource.bytes
        ? {
            kind: "rgba",
            key: resource.key,
            width: resource.width,
            height: resource.height,
            bytes: resource.bytes,
          }
        : { kind: "encoded", bytes, header: resource },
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
  ): Promise<void> {
    signal?.throwIfAborted();
    const key = JSON.stringify([revision, sheets, profile]);
    if (this.prepared?.client === client && this.prepared.key === key) return;
    this.prepared = undefined;
    const keys = new Set<string>();
    for (const sheet of sheets) {
      const pictures = await client.execute({
        operation: "picturesXlsx",
        revision: revision,
        sheet: sheet,
        profile: profile,
      });
      for (const item of pictures.items) keys.add(item.key);
    }
    this.retainImageKeys(keys);
    for (const key of keys) {
      if (!this.imageKeys.has(key))
        await this.add(
          client,
          revision,
          key,
          await client.execute({
            operation: "prepareImageXlsx",
            revision: revision,
            key: key,
          }),
          signal,
        );
    }
    signal?.throwIfAborted();
    this.prepared = { client, key };
  }
}
