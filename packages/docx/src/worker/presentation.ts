import {
  closeSurfaceBitmaps,
  decodeBitmap,
  imageBitmapFromPixels,
  imageDiagnostic,
  imageTargets,
  materializeImage,
  type SurfaceBitmap,
} from "@wasmoffice/web-core/image";
import {
  DocumentError,
  isFontPendingResult,
  type FontPendingResult,
} from "@wasmoffice/wasm/abi/session";
import type { DocxCommand } from "../core/docx-command.js";
import type {
  DocxPresentationRequest,
  DocxPresentation,
} from "../core/docx-frame.js";
import type { FoundationSession } from "../core/docx-session.js";
import { readDocxFile } from "./file.js";

export async function presentDocx(
  session: FoundationSession,
  {
    selectionView,
    knownImages,
    viewPage,
    imageScale = 96 / 72,
    reuseLayoutId,
  }: DocxPresentationRequest,
  signal: AbortSignal,
): Promise<DocxPresentation | FontPendingResult> {
  const request = {
    operation: "layout",
    selectionView,
    viewPage,
    reuseLayoutId,
  } as const;
  const execute = <C extends DocxCommand>(command: C) =>
    readDocxFile(session, () => session.execute(command), signal);
  const initial = await execute({
    ...request,
    prepareImages: true,
    encodedImages: true,
  });
  if (isFontPendingResult(initial)) return initial;
  const known = new Set(knownImages);
  const bitmaps: SurfaceBitmap[] = [];
  const diagnostics: string[] = [];
  const unavailableImages: string[] = [];
  try {
    if ("missingImages" in initial) {
      for (const key of initial.missingImages) {
        try {
          const { bitmap, rgba } = await materializeImage(
            await execute({ operation: "imageSource", key }),
            signal,
          );
          try {
            const identity = await execute({
              operation: "addImage",
              key,
              width: bitmap.width,
              height: bitmap.height,
              rgba,
              preserveLayout: reuseLayoutId !== undefined,
            });
            if (known.has(identity)) bitmap.close();
            else {
              known.add(identity);
              bitmaps.push({ key: identity, bitmap });
            }
          } catch (error) {
            bitmap.close();
            throw error;
          }
        } catch (error) {
          if (error instanceof DocumentError && error.code === "invalid-source")
            throw error;
          diagnostics.push(imageDiagnostic(signal, key, error));
          unavailableImages.push(key);
        }
      }
    }
    const layout =
      "missingImages" in initial
        ? await execute({ ...request, unavailableImages })
        : initial;
    if (isFontPendingResult(layout)) {
      closeSurfaceBitmaps(bitmaps);
      return layout;
    }
    const targets = layout.images.length
      ? imageTargets(layout, imageScale)
      : undefined;
    for (const key of layout.images) {
      signal.throwIfAborted();
      if (known.has(key)) continue;
      try {
        const image = await execute({ operation: "drawingImage", key });
        const bitmap =
          image.kind === "encoded"
            ? await decodeBitmap(
                image.bytes,
                image.header,
                signal,
                undefined,
                targets?.get(key),
              )
            : await imageBitmapFromPixels(
                image.width,
                image.height,
                image.bytes,
              );
        bitmaps.push({
          key,
          bitmap,
          ...(image.kind === "rgba" && targets?.get(key)?.retainPixels
            ? { pixels: image.bytes }
            : {}),
        });
      } catch (error) {
        if (error instanceof DocumentError && error.code === "invalid-source")
          throw error;
        diagnostics.push(imageDiagnostic(signal, key, error));
      }
    }
    signal.throwIfAborted();
    layout.diagnostics.push(...diagnostics);
    return { layout, bitmaps, imageScale };
  } catch (error) {
    closeSurfaceBitmaps(bitmaps);
    throw error;
  }
}

export async function exportDocxPdf(
  session: FoundationSession,
  request: Extract<DocxCommand, { operation: "exportPdf" }>,
  signal: AbortSignal,
): Promise<Uint8Array | FontPendingResult> {
  const prepared = new Set<string>();
  for (;;) {
    signal.throwIfAborted();
    try {
      const output = await readDocxFile(
        session,
        () => session.execute(request),
        signal,
      );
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
      const { bitmap, rgba } = await materializeImage(
        await readDocxFile(
          session,
          () => session.execute({ operation: "imageSource", key }),
          signal,
        ),
        signal,
      );
      try {
        session.execute({
          operation: "addImage",
          key,
          rgba,
          width: bitmap.width,
          height: bitmap.height,
          preserveLayout: true,
        });
      } finally {
        bitmap.close();
      }
    }
  }
}
