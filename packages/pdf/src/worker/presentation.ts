import {
  closeSurfaceBitmaps,
  decodeImage,
  fitImageSize,
  imageBitmapFromPixels,
  imageDiagnostic,
  imageTargets,
} from "@wasmoffice/web-core/image";
import {
  DocumentError,
  isFontPendingResult,
  type FontPendingResult,
} from "@wasmoffice/wasm/abi/session";
import type {
  PdfBitmapRequest,
  PdfFramePresentation,
  PdfPresentation,
  PdfSurfaceBitmap,
  PdfViewRequest,
} from "../core/pdf-frame.js";
import type { PdfCommand, PdfResult } from "../core/pdf-types.js";
import { sampleJpeg } from "./jpeg-samples.js";

type Dispatch = <C extends PdfCommand>(command: C) => Promise<PdfResult<C>>;
type Render = Extract<PdfCommand, { operation: "renderPdfPage" }>;

export async function preparePdfBitmaps(
  dispatch: Dispatch,
  { layoutId, images, targets }: Omit<PdfBitmapRequest, "operation">,
  signal: AbortSignal,
  checkpoint?: () => Promise<void>,
): Promise<{ bitmaps: PdfSurfaceBitmap[]; diagnostics: string[] }> {
  const bitmaps: PdfSurfaceBitmap[] = [];
  const diagnostics: string[] = [];
  const display = new Map(targets);
  try {
    for (const key of images) {
      if (checkpoint) await checkpoint();
      signal.throwIfAborted();
      try {
        let resource = await dispatch({ operation: "imagePdf", layoutId, key });
        if (resource.kind === "jpeg") {
          const { width, height, header, bytes } = resource;
          const size =
            "width" in header &&
            (width !== header.width || height !== header.height)
              ? { width, height }
              : undefined;
          let pixels: Uint8Array;
          if (resource.sourceSamples) {
            pixels = await sampleJpeg(bytes, header, width, height);
          } else {
            const decoded = await decodeImage(bytes, header, signal, size);
            pixels = decoded.rgba;
            decoded.bitmap.close();
          }
          signal.throwIfAborted();
          resource = await dispatch({
            operation: "decodedImagePdf",
            layoutId,
            key,
            width,
            height,
            bytes: pixels,
          });
        }
        const { width, height, bytes } = resource;
        // Object keys can survive an image replacement. Match decoded pixels.
        const digest = checkpoint
          ? undefined
          : await globalThis.crypto?.subtle?.digest("SHA-256", bytes.slice());
        signal.throwIfAborted();
        const target = display.get(key);
        const bitmap = await imageBitmapFromPixels(
          width,
          height,
          bytes,
          target && fitImageSize(resource, target),
        );
        const contentId = digest
          ? `${bitmap.width}:${bitmap.height}:${String.fromCharCode(...new Uint8Array(digest))}`
          : undefined;
        bitmaps.push({
          key,
          bitmap,
          ...(contentId !== undefined && { contentId }),
        });
      } catch (error) {
        diagnostics.push(imageDiagnostic(signal, key, error));
      }
    }
    signal.throwIfAborted();
    return { bitmaps, diagnostics };
  } catch (error) {
    closeSurfaceBitmaps(bitmaps);
    throw error;
  }
}

export async function presentPdf(
  dispatch: Dispatch,
  request: Render,
  signal: AbortSignal,
  release: boolean,
  checkpoint?: () => Promise<void>,
  imageScale?: number | "thumbnail",
): Promise<PdfPresentation | FontPendingResult> {
  if (checkpoint) await checkpoint();
  signal.throwIfAborted();
  const layout = await dispatch(request);
  if (isFontPendingResult(layout)) return layout;
  const region = layout.regions[0];
  const scale =
    imageScale === "thumbnail"
      ? region && Math.min(1 / 3, 256 / Math.max(region.width, region.height))
      : imageScale;
  let done = false;
  try {
    const result = {
      layout,
      ...(await preparePdfBitmaps(
        dispatch,
        {
          layoutId: layout.id,
          images: layout.images,
          ...(scale === undefined
            ? {}
            : { targets: [...imageTargets(layout, scale)] }),
        },
        signal,
        checkpoint,
      )),
    };
    layout.diagnostics.push(...result.diagnostics);
    done = true;
    return result;
  } finally {
    if ((release || !done) && !layout.reused)
      await dispatch({ operation: "releasePdfView", layoutId: layout.id });
  }
}

export async function presentPdfFrame(
  dispatch: Dispatch,
  request: PdfViewRequest,
  revision: number,
  page: string,
  signal: AbortSignal,
): Promise<PdfFramePresentation | FontPendingResult> {
  const reading = request.readingPages !== undefined;
  const render = (id: string) =>
    presentPdf(
      dispatch,
      {
        operation: "renderPdfPage",
        revision,
        page: id,
        ...(reading ? { activate: false, reuse: true } : {}),
      },
      signal,
      false,
      undefined,
      request.imageScale,
    );
  const active = await render(page);
  if (isFontPendingResult(active)) return active;
  const views: PdfPresentation[] = [];
  const limitedPages: string[] = [];
  try {
    if (reading) {
      const sel = await dispatch({
        operation: "selectPdf",
        layoutId: active.layout.id,
        anchor: 0,
        focus: 0,
      });
      if (isFontPendingResult(sel)) return sel;
    }
    for (const id of request.readingPages ?? []) {
      if (id === page) continue;
      try {
        const nextView = await render(id);
        if (isFontPendingResult(nextView)) {
          for (const view of [active, ...views]) {
            closeSurfaceBitmaps(view.bitmaps);
            if (!view.layout.reused)
              await dispatch({
                operation: "releasePdfView",
                layoutId: view.layout.id,
              });
          }
          return nextView;
        }
        views.push(nextView);
      } catch (error) {
        if (
          !(error instanceof DocumentError) ||
          error.code !== "limit-exceeded" ||
          !error.message.startsWith("Release PDF views")
        )
          throw error;
        limitedPages.push(id);
      }
    }
    return { ...active, views, limitedPages };
  } catch (error) {
    for (const view of [active, ...views]) {
      closeSurfaceBitmaps(view.bitmaps);
      if (!view.layout.reused)
        await dispatch({
          operation: "releasePdfView",
          layoutId: view.layout.id,
        });
    }
    throw error;
  }
}
