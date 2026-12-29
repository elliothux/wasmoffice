import {
  DocumentError,
  isFontPendingResult,
  type FontPendingResult,
} from "@wasmoffice/wasm/abi/session";
import { rasterThumbnail } from "@wasmoffice/web-core/thumbnail";
import {
  closeSurfaceBitmaps,
  imageColorPlane,
  imageBitmapFromPixels,
  imageDiagnostic,
  imageTargets,
  materializeImage,
  type ImageTarget,
} from "@wasmoffice/web-core/image";
import type { PptxCommand } from "../core/pptx-command.js";
import type {
  PptxBitmaps,
  PptxPresentation,
  PptxPreviewRequest,
  PptxViewRequest,
} from "../core/pptx-frame.js";
import type { PptxResult } from "../core/pptx.js";

type Dispatch = <C extends PptxCommand>(command: C) => Promise<PptxResult<C>>;

export async function preparePptxBitmaps(
  dispatch: Dispatch,
  keys: string[],
  knownImages: string[],
  signal: AbortSignal,
  preview?: string,
  targets?: ReadonlyMap<string, ImageTarget>,
): Promise<PptxBitmaps> {
  const known = new Set(knownImages);
  const result: PptxBitmaps = { bitmaps: [], identities: [] };
  const diagnostics: string[] = [];
  const target = preview === undefined ? {} : { preview };
  try {
    for (const key of keys) {
      signal.throwIfAborted();
      try {
        const image = await dispatch({
          operation: "prepareImagePptx",
          key,
          encodedImages: true,
          ...target,
        });
        if (image.key && known.has(image.key)) {
          result.identities.push([key, image.key]);
          continue;
        }
        let { bitmap, rgba } = await materializeImage(
          image,
          signal,
          preview === undefined
            ? targets?.get(image.key ?? key)
            : {
                width: 256,
                height: 256,
                maxEdge: 512,
                maxPixels: Math.max(4096, Math.floor(262144 / keys.length)),
              },
        );
        try {
          let identity = image.key;
          if (!identity) {
            const { width, height } = bitmap;
            const registered = await dispatch({
              operation: "imagePptx",
              key,
              ...target,
              width,
              height,
              bytes: rgba,
            });
            identity = registered.key;
            if (registered.recolored) {
              bitmap.close();
              rgba = registered.recolored;
              bitmap = await imageBitmapFromPixels(width, height, rgba);
            }
          }
          result.identities.push([key, identity]);
          if (known.has(identity)) {
            bitmap.close();
            continue;
          }
          const colors = await imageColorPlane(
            bitmap.width,
            bitmap.height,
            rgba,
          );
          result.bitmaps.push({
            key: identity,
            bitmap,
            ...(colors ? { colors } : {}),
          });
          known.add(identity);
        } catch (error) {
          bitmap.close();
          throw error;
        }
      } catch (error) {
        diagnostics.push(imageDiagnostic(signal, key, error));
      }
    }
    signal.throwIfAborted();
    return diagnostics.length ? { ...result, diagnostics } : result;
  } catch (error) {
    closeSurfaceBitmaps(result.bitmaps);
    throw error;
  }
}

export async function presentPptx(
  dispatch: Dispatch,
  { knownImages, gridScale, imageScale = 96 / 72 }: PptxViewRequest,
  signal: AbortSignal,
): Promise<PptxPresentation | FontPendingResult> {
  const layoutCommand = {
    operation: "layoutPptx",
    encodedImages: true,
  } as const;
  let layout = await dispatch(layoutCommand).catch((error: unknown) => {
    if (!(error instanceof DocumentError) || error.code !== "missing-image")
      throw error;
    return undefined;
  });
  if (layout && isFontPendingResult(layout)) return layout;
  let resources: PptxBitmaps = { bitmaps: [], identities: [] };
  try {
    if (!layout || layout.images.some((key) => !knownImages.includes(key))) {
      const keys = await dispatch({
        operation: "imageKeysPptx",
        all: false,
        hidden: false,
      });
      resources = await preparePptxBitmaps(
        dispatch,
        keys,
        knownImages,
        signal,
        undefined,
        // Retain the source grid for modest reductions under the shared budget.
        layout && imageTargets(layout, imageScale * 2),
      );
      if (
        !layout ||
        resources.identities.some(([key]) =>
          layout?.images.includes(`unavailable:${key}`),
        )
      ) {
        layout = await dispatch(layoutCommand);
        if (isFontPendingResult(layout)) {
          closeSurfaceBitmaps(resources.bitmaps);
          return layout;
        }
      }
    }
    const have = new Set([
      ...knownImages,
      ...resources.identities.map(([, id]) => id),
    ]);
    const missingBmp = layout.images.filter(
      (key) => key.startsWith("bmp:") && !have.has(key),
    );
    if (missingBmp.length) {
      const bmpResources = await preparePptxBitmaps(
        dispatch,
        missingBmp,
        [...have],
        signal,
      );
      resources.bitmaps.push(...bmpResources.bitmaps);
      resources.identities.push(...bmpResources.identities);
      if (bmpResources.diagnostics)
        (resources.diagnostics ??= []).push(...bmpResources.diagnostics);
    }
    const selection = await dispatch({
      operation: "selectionPptx",
      layoutId: layout.id,
      ...(gridScale === undefined ? {} : { gridScale }),
    });
    signal.throwIfAborted();
    if (resources.diagnostics)
      layout.diagnostics.push(...resources.diagnostics);
    return { layout, selection, imageScale, ...resources };
  } catch (error) {
    closeSurfaceBitmaps(resources.bitmaps);
    throw error;
  }
}

export async function exportPptxPdf(
  dispatch: Dispatch,
  request: Extract<PptxCommand, { operation: "exportPptxPdf" }>,
  signal: AbortSignal,
): Promise<Uint8Array | FontPendingResult> {
  const prepared = new Set<string>();
  for (;;) {
    signal.throwIfAborted();
    try {
      const output = await dispatch(request);
      if (isFontPendingResult(output)) return output;
      return output;
    } catch (error) {
      if (
        !(error instanceof DocumentError) ||
        error.code !== "missing-image" ||
        !error.part ||
        prepared.has(error.part)
      )
        throw error;
      const key = error.part;
      prepared.add(key);
      const image = await dispatch({ operation: "prepareImagePptx", key });
      if (image.kind === "rgba") continue;
      const { bitmap, rgba } = await materializeImage(image, signal);
      try {
        await dispatch({
          operation: "imagePptx",
          key,
          width: bitmap.width,
          height: bitmap.height,
          bytes: rgba,
        });
      } finally {
        bitmap.close();
      }
    }
  }
}

export async function previewPptx(
  dispatch: Dispatch,
  { slide, revision }: PptxPreviewRequest,
  signal: AbortSignal,
): Promise<ImageBitmap | FontPendingResult> {
  const keys = await dispatch({
    operation: "previewKeysPptx",
    slide,
    revision,
  });
  const resources = await preparePptxBitmaps(dispatch, keys, [], signal, slide);
  const layout = await (async () => {
    try {
      signal.throwIfAborted();
      const next = await dispatch({
        operation: "previewPptx",
        slide,
        revision,
      });
      if (isFontPendingResult(next)) {
        closeSurfaceBitmaps(resources.bitmaps);
        return next;
      }
      const missingBmp = next.images.filter(
        (key) => key.startsWith("bmp:") && !keys.includes(key),
      );
      if (missingBmp.length) {
        const bmpResources = await preparePptxBitmaps(
          dispatch,
          missingBmp,
          keys,
          signal,
        );
        resources.bitmaps.push(...bmpResources.bitmaps);
      }
      return next;
    } catch (error) {
      closeSurfaceBitmaps(resources.bitmaps);
      throw error;
    }
  })();
  if (isFontPendingResult(layout)) return layout;
  return rasterThumbnail(layout, resources.bitmaps, signal, {
    smoothing: "medium",
    proportionalStrokes: true,
  });
}
