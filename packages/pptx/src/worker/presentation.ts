import { DocumentError } from "@open-document/wasm/abi/session";
import { rasterThumbnail } from "@open-document/web-core/thumbnail";
import {
  closeSurfaceBitmaps,
  imageColorPlane,
  imageBitmapFromPixels,
  imageDiagnostic,
  imageTargets,
  materializeImage,
  type ImageTarget,
} from "@open-document/web-core/image";
import type { PptxCommand } from "../core/pptx-command.js";
import type {
  PptxBitmaps,
  PptxPresentation,
  PptxPreviewRequest,
  PptxViewRequest,
} from "../core/pptx-frame.js";
import type { PptxResult } from "../core/pptx.js";

type Dispatch = <C extends PptxCommand>(command: C) => Promise<PptxResult<C>>;

async function materializePptxImage(
  key: string,
  image: Parameters<typeof materializeImage>[0],
  signal: AbortSignal,
  target?: ImageTarget,
) {
  const { bitmap, rgba } = await materializeImage(image, signal, target);
  if (image.kind !== "encoded" || !key.startsWith("#duotone:"))
    return { bitmap, rgba };
  const ramp = new Uint8Array(256 * 3);
  for (let channel = 0; channel < 3; channel++) {
    const start = 9 + channel * 2;
    const dark = Number.parseInt(key.slice(start, start + 2), 16);
    const light = Number.parseInt(key.slice(start + 6, start + 8), 16);
    for (let y = 0; y < 256; y++)
      ramp[y * 3 + channel] =
        Math.floor((dark * (255 - y)) / 255) + Math.floor((light * y) / 255);
  }
  const { width, height } = bitmap;
  bitmap.close();
  for (let i = 0; i < rgba.length; i += 4) {
    const y = (76 * rgba[i]! + 151 * rgba[i + 1]! + 29 * rgba[i + 2]!) >> 8;
    rgba[i] = ramp[y * 3]!;
    rgba[i + 1] = ramp[y * 3 + 1]!;
    rgba[i + 2] = ramp[y * 3 + 2]!;
  }
  signal.throwIfAborted();
  return { bitmap: await imageBitmapFromPixels(width, height, rgba), rgba };
}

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
        const { bitmap, rgba } = await materializePptxImage(
          key,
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
          const identity =
            image.key ??
            (
              await dispatch({
                operation: "imagePptx",
                key,
                ...target,
                width: bitmap.width,
                height: bitmap.height,
                bytes: rgba,
              })
            ).key;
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
  { profile, knownImages, gridScale, imageScale = 96 / 72 }: PptxViewRequest,
  signal: AbortSignal,
): Promise<PptxPresentation> {
  const layoutCommand = {
    operation: "layoutPptx",
    profile,
    encodedImages: true,
  } as const;
  let layout = await dispatch(layoutCommand).catch((error: unknown) => {
    if (!(error instanceof DocumentError) || error.code !== "missing-image")
      throw error;
    return undefined;
  });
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
      layout ??= await dispatch(layoutCommand);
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
): Promise<Uint8Array> {
  const prepared = new Set<string>();
  for (;;) {
    signal.throwIfAborted();
    try {
      return await dispatch(request);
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
      const { bitmap, rgba } = await materializePptxImage(key, image, signal);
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
  { slide, revision, profile }: PptxPreviewRequest,
  signal: AbortSignal,
): Promise<ImageBitmap> {
  const keys = await dispatch({
    operation: "previewKeysPptx",
    slide,
    revision,
  });
  const resources = await preparePptxBitmaps(dispatch, keys, [], signal, slide);
  const layout = await (async () => {
    try {
      signal.throwIfAborted();
      return await dispatch({
        operation: "previewPptx",
        slide,
        revision,
        profile,
      });
    } catch (error) {
      closeSurfaceBitmaps(resources.bitmaps);
      throw error;
    }
  })();
  return rasterThumbnail(layout, resources.bitmaps, signal, "medium");
}
