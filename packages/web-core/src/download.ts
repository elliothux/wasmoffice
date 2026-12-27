import { DocumentError } from "@wasmoffice/wasm";

export async function deliverPackage<
  T extends {
    name: string;
    bytes: Uint8Array;
    blob?: Blob;
    stream?: ReadableStream<Uint8Array>;
    fileHandle?: Promise<FileSystemFileHandle>;
  },
>(
  output: T,
  type: string,
  onSave?: (output: T) => Promise<void> | void,
): Promise<{ destination: "host" | "download"; file?: File }> {
  if (output.stream) {
    try {
      if (onSave) {
        await deliverHostStream(output, output.stream, onSave);
        return { destination: "host" };
      }
      if (!output.fileHandle)
        throw new DocumentError(
          "save-destination-unavailable",
          "Streamed saves need a destination file",
          "",
          -1,
          "save",
        );
      return {
        destination: "host",
        file: await writeStreamToFile(await output.fileHandle, output.stream),
      };
    } catch (error) {
      await output.stream.cancel(error).catch(() => undefined);
      throw error;
    }
  }
  if (onSave) {
    await onSave(output);
    return { destination: "host" };
  }
  downloadBytes(output.blob ?? output.bytes, type, output.name);
  return { destination: "download" };
}

async function deliverHostStream<T>(
  output: T,
  source: ReadableStream<Uint8Array>,
  onSave: (output: T) => Promise<void> | void,
): Promise<void> {
  const reader = source.getReader();
  let complete = false;
  let failure: unknown;
  const stream = new ReadableStream<Uint8Array>(
    {
      async pull(controller) {
        const next = await reader.read();
        if (next.done) {
          complete = true;
          controller.close();
        } else controller.enqueue(next.value);
      },
      cancel: (reason: unknown) => reader.cancel(reason),
    },
    { highWaterMark: 0 },
  );
  try {
    await onSave({ ...output, stream });
    if (!complete)
      throw new DocumentError(
        "incomplete-save",
        "The host did not finish reading the save stream",
        "",
        -1,
        "save",
      );
  } catch (error) {
    failure = error;
    throw error;
  } finally {
    if (!complete) await reader.cancel(failure).catch(() => undefined);
    reader.releaseLock();
  }
}

/** Write a chunked package to a file chosen by the user. The handle is not seeked as a blob. */
export async function writeStreamToFile(
  handle: FileSystemFileHandle,
  stream: ReadableStream<Uint8Array>,
): Promise<File> {
  const writable = await handle.createWritable();
  const reader = stream.getReader();
  try {
    for (;;) {
      const next = await reader.read();
      if (next.done) break;
      await writable.write(next.value.slice());
    }
    await writable.close();
    return await handle.getFile();
  } catch (error) {
    await reader.cancel(error).catch(() => undefined);
    await writable.abort().catch(() => undefined);
    throw error;
  } finally {
    reader.releaseLock();
  }
}

/** Download one completed output and release its platform URL. */
export function downloadBytes(
  bytes: Uint8Array | Blob,
  type: string,
  filename: string,
): void {
  const body =
    bytes instanceof Blob
      ? bytes.type === type
        ? bytes
        : new Blob([bytes], { type })
      : new Blob([new Uint8Array(bytes).buffer], { type });
  const url = URL.createObjectURL(body);
  const link = document.createElement("a");
  link.href = url;
  link.download = filename;
  link.click();
  const release = () => URL.revokeObjectURL(url);
  // Revoking a large file-backed blob in this turn cancels the download.
  if (body.size > 32 * 1024 * 1024) setTimeout(release, 120_000);
  else release();
}
export const docxContentType =
  "application/vnd.openxmlformats-officedocument.wordprocessingml.document";
