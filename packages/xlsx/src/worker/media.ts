import type { ImagePreparation } from "@wasmoffice/wasm/abi/drawing";
import { DocumentError } from "@wasmoffice/wasm/abi/session";
import { readDocumentRanges } from "@wasmoffice/wasm/range-session";
import { openedXlsx } from "./file.js";
import {
  closeSurfaceBitmaps,
  decodeBitmap,
  imageBitmapFromPixels,
  imageDiagnostic,
  materializeImage,
  type ImageTarget,
} from "@wasmoffice/web-core/image";
import type { XlsxSession } from "../core/xlsx-session.js";
import type { XlsxBitmaps, XlsxMediaRequest } from "../core/xlsx-media.js";

export async function prepareXlsxMedia(
  session: XlsxSession,
  command: XlsxMediaRequest,
  signal: AbortSignal,
): Promise<XlsxBitmaps> {
  const { revision } = command;
  const source = openedXlsx(session)?.source;
  const read = <T>(run: () => T) =>
    source
      ? readDocumentRanges(
          source,
          run,
          (bytes) => session.supplyRange(bytes),
          signal,
        )
      : run();
  const result: XlsxBitmaps = { identities: [], bitmaps: [] };
  const add = async (
    key: string,
    image: ImagePreparation,
    print: boolean,
    upload = false,
    target?: ImageTarget,
  ) => {
    if (!upload && image.kind === "encoded" && image.key) {
      const bitmap = await decodeBitmap(
        image.bytes,
        image.header,
        signal,
        undefined,
        target,
      );
      result.bitmaps.push({ key: image.key, bitmap });
      result.identities.push([key, image.key]);
      return;
    }
    if (!upload && !print && image.kind === "rgba") {
      const bitmap = await imageBitmapFromPixels(
        image.width,
        image.height,
        image.bytes,
      );
      result.bitmaps.push({ key: image.key, bitmap });
      result.identities.push([key, image.key]);
      return;
    }
    const { bitmap, rgba } = await materializeImage(image, signal, target);
    try {
      const identity =
        image.kind === "rgba" && !upload
          ? image.key
          : session.execute({
              operation: "imageXlsx",
              revision,
              key,
              width: bitmap.width,
              height: bitmap.height,
              bytes: rgba,
            });
      result.bitmaps.push({
        key: identity,
        bitmap,
        ...(print ? { pixels: rgba } : {}),
      });
      result.identities.push([key, identity]);
    } catch (error) {
      bitmap.close();
      throw error;
    }
  };
  try {
    signal.throwIfAborted();
    if (command.operation === "prepareXlsxUpload") {
      const resource = session.execute({
        operation: "pictureResourceXlsx",
        revision,
        bytes: command.bytes,
        preparePixels: true,
      });
      await add(
        resource.key,
        resource.bytes
          ? {
              kind: "rgba",
              key: resource.key,
              width: resource.width,
              height: resource.height,
              bytes: resource.bytes,
            }
          : { kind: "encoded", bytes: command.bytes, header: resource },
        false,
        true,
      );
    } else {
      const known = new Map(command.known);
      const targets = new Map<string, ImageTarget>();
      const scale = command.imageScale ?? 96 / 72;
      for (const sheet of command.sheets) {
        const pictures = await read(() =>
          session.execute({
            operation: "picturesXlsx",
            revision,
            sheet,
          }),
        );
        for (const { key, width, height, crop } of pictures.items) {
          const previous = targets.get(key);
          targets.set(key, {
            width: Math.max(
              previous?.width ?? 0,
              (width * scale) / (1 - crop[0]! - crop[2]!),
            ),
            height: Math.max(
              previous?.height ?? 0,
              (height * scale) / (1 - crop[1]! - crop[3]!),
            ),
          });
        }
      }
      const maxPixels = Math.max(4096, Math.floor(4194304 / targets.size));
      for (const [key, target] of targets) {
        signal.throwIfAborted();
        const identity = known.get(key);
        if (identity !== undefined) result.identities.push([key, identity]);
        else {
          try {
            const image = await read(() =>
              session.execute({
                operation: "prepareImageXlsx",
                revision,
                key,
                encodedImages: !command.print,
              }),
            );
            await add(
              key,
              image,
              command.print,
              false,
              command.print ? undefined : { ...target, maxPixels },
            );
          } catch (error) {
            if (
              command.print ||
              (error instanceof DocumentError &&
                error.code === "invalid-source")
            )
              throw error;
            (result.diagnostics ??= []).push(
              imageDiagnostic(signal, key, error),
            );
          }
        }
      }
    }
    signal.throwIfAborted();
    return result;
  } catch (error) {
    closeSurfaceBitmaps(result.bitmaps);
    throw error;
  }
}

export async function hydrateXlsxBitmapGlyphs(
  session: XlsxSession,
  revision: number,
  images: readonly string[],
  known: readonly [string, string][],
  target: XlsxBitmaps,
  signal: AbortSignal,
): Promise<void> {
  const have = new Set([
    ...known.map(([, id]) => id),
    ...target.identities.map(([, id]) => id),
  ]);
  const missing = images.filter(
    (key) => key.startsWith("bmp:") && !have.has(key),
  );
  if (missing.length === 0) return;
  const source = openedXlsx(session)?.source;
  const read = <T>(run: () => T) =>
    source
      ? readDocumentRanges(
          source,
          run,
          (bytes) => session.supplyRange(bytes),
          signal,
        )
      : run();
  for (const key of missing) {
    signal.throwIfAborted();
    try {
      const image = await read(() =>
        session.execute({
          operation: "prepareImageXlsx",
          revision,
          key,
          encodedImages: true,
        }),
      );
      if (image.kind === "encoded") {
        const bitmap = await decodeBitmap(image.bytes, image.header, signal);
        target.bitmaps.push({ key, bitmap });
        target.identities.push([key, key]);
      } else {
        const bitmap = await imageBitmapFromPixels(
          image.width,
          image.height,
          image.bytes,
        );
        target.bitmaps.push({ key, bitmap });
        target.identities.push([key, key]);
      }
    } catch (error) {
      if (error instanceof DocumentError && error.code === "invalid-source")
        throw error;
      (target.diagnostics ??= []).push(imageDiagnostic(signal, key, error));
    }
  }
}
