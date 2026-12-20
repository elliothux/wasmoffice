import { DocumentError } from "./abi/session.js";

/** Keep the bytes and length stable for the lifetime of a reader. */
export interface RangeSource {
  readonly size: number;
  read(
    offset: number,
    length: number,
    signal?: AbortSignal,
  ): Uint8Array | Promise<Uint8Array>;
}

export interface HttpRangeFile {
  readonly url: string;
  readonly size: number;
  readonly etag: string;
}

function httpError(message: string, offset = 0): DocumentError {
  return new DocumentError("invalid-source", message, "", offset);
}

function positiveDecimal(text: string | null): number | undefined {
  if (text === null || !/^\d+$/.test(text)) return undefined;
  const number = Number(text);
  return Number.isSafeInteger(number) && number > 0 ? number : undefined;
}

function strongETag(value: string | null): value is string {
  return value !== null && /^"[\x21\x23-\x7e\x80-\xff]*"$/.test(value);
}

async function requestRange(
  url: string,
  offset: number,
  end: number,
  signal?: AbortSignal,
  etag?: string,
): Promise<Response> {
  signal?.throwIfAborted();
  const target = new URL(url);
  if (
    !["http:", "https:"].includes(target.protocol) ||
    target.username ||
    target.password
  )
    throw httpError("Invalid remote document URL");
  try {
    return await fetch(target, {
      headers: {
        Range: `bytes=${offset}-${end}`,
        ...(etag === undefined ? {} : { "If-Match": etag }),
      },
      credentials: "same-origin",
      redirect: "error",
      cache: "no-store",
      ...(signal === undefined ? {} : { signal }),
    });
  } catch {
    signal?.throwIfAborted();
    throw httpError("Unable to fetch the remote document", offset);
  }
}

function contentRange(response: Response, offset: number, end: number): number {
  const match = /^bytes (\d+)-(\d+)\/(\d+)$/.exec(
    response.headers.get("Content-Range") ?? "",
  );
  const size = positiveDecimal(match?.[3] ?? null);
  if (
    response.status !== 206 ||
    Number(match?.[1]) !== offset ||
    Number(match?.[2]) !== end ||
    size === undefined ||
    size <= end
  )
    throw httpError(`Invalid HTTP range response (${response.status})`, offset);
  return size;
}

async function exactBody(
  response: Response,
  length: number,
  signal?: AbortSignal,
): Promise<Uint8Array<ArrayBuffer>> {
  const encoding = response.headers.get("Content-Encoding");
  const header = response.headers.get("Content-Length");
  if (
    (encoding !== null && encoding.toLowerCase() !== "identity") ||
    (header !== null && positiveDecimal(header) !== length) ||
    !response.body
  )
    throw httpError("Invalid HTTP document body headers");
  const reader = response.body.getReader();
  try {
    const bytes = new Uint8Array(length);
    let at = 0;
    for (;;) {
      const { done, value } = await reader.read().catch(() => {
        signal?.throwIfAborted();
        throw httpError("HTTP document body is incomplete");
      });
      signal?.throwIfAborted();
      if (done) break;
      if (value.byteLength > length - at)
        throw httpError("HTTP document body is too long");
      bytes.set(value, at);
      at += value.byteLength;
    }
    if (at !== length) throw httpError("HTTP document body is incomplete");
    return bytes;
  } finally {
    void reader.cancel().catch(() => undefined);
    reader.releaseLock();
  }
}

/** Resolve a URL once before opening a candidate Worker. A full response is an immutable snapshot. */
export async function openHttpRange(
  url: string,
  fileLimit: number,
  wholeLimit: number,
  signal?: AbortSignal,
): Promise<HttpRangeFile | Uint8Array<ArrayBuffer>> {
  let absolute: URL;
  try {
    absolute = new URL(url, globalThis.location?.href);
  } catch {
    throw httpError("Invalid remote document URL");
  }
  absolute.hash = "";
  const response = await requestRange(absolute.href, 0, 0, signal);
  try {
    if (response.status === 200) {
      const size = positiveDecimal(response.headers.get("Content-Length"));
      if (size === undefined || size > Math.min(fileLimit, wholeLimit))
        throw httpError("HTTP whole document exceeds budget or has no length");
      return await exactBody(response, size, signal);
    }
    const size = contentRange(response, 0, 0);
    const etag = response.headers.get("ETag");
    if (!strongETag(etag)) throw httpError("HTTP ranges require a strong ETag");
    if (size > fileLimit) throw httpError("HTTP document input exceeds budget");
    await exactBody(response, 1, signal);
    return { url: absolute.href, size, etag };
  } finally {
    if (!response.bodyUsed) void response.body?.cancel().catch(() => undefined);
  }
}

/** Read only the representation named by the original strong ETag and total length. */
export function httpRangeSource(file: HttpRangeFile): RangeSource {
  if (
    !Number.isSafeInteger(file.size) ||
    file.size <= 0 ||
    !strongETag(file.etag)
  )
    throw httpError("Invalid pinned HTTP source");
  return {
    size: file.size,
    async read(offset, length, signal) {
      if (
        !Number.isSafeInteger(offset) ||
        !Number.isSafeInteger(length) ||
        offset < 0 ||
        length <= 0 ||
        length > file.size - offset
      )
        throw httpError("Invalid HTTP source range", offset);
      const end = offset + length - 1;
      const response = await requestRange(
        file.url,
        offset,
        end,
        signal,
        file.etag,
      );
      try {
        if (
          contentRange(response, offset, end) !== file.size ||
          response.headers.get("ETag") !== file.etag
        )
          throw httpError("HTTP document version changed", offset);
        return await exactBody(response, length, signal);
      } finally {
        if (!response.bodyUsed)
          void response.body?.cancel().catch(() => undefined);
      }
    },
  };
}

export function fileRangeSource(file: Blob | HttpRangeFile): RangeSource {
  return file instanceof Blob ? blobRangeSource(file) : httpRangeSource(file);
}

export function blobRangeSource(file: Blob): RangeSource {
  return {
    size: file.size,
    async read(offset, length) {
      return new Uint8Array(
        await file.slice(offset, offset + length).arrayBuffer(),
      );
    },
  };
}

/** Supply exact ranges requested by Wasm before retrying the operation. */
export async function readSourceRanges<T>(
  source: RangeSource,
  run: () => T,
  supply: (bytes: Uint8Array) => void,
  signal?: AbortSignal,
): Promise<T> {
  for (;;) {
    signal?.throwIfAborted();
    try {
      return run();
    } catch (error) {
      if (
        !(error instanceof DocumentError) ||
        error.code !== "source-range-required"
      )
        throw error;
      const requested = requestedRange(error);
      const { offset, length } = requested;
      if (
        !Number.isSafeInteger(offset) ||
        !Number.isSafeInteger(length) ||
        offset < 0 ||
        length <= 0 ||
        length > 64 * 1024 * 1024 ||
        length > source.size - offset
      )
        throw new DocumentError(
          "invalid-source",
          "Invalid source range",
          "",
          offset,
        );
      const bytes = await source.read(offset, length, signal);
      signal?.throwIfAborted();
      if (!(bytes instanceof Uint8Array) || bytes.length !== length)
        throw new DocumentError(
          "truncated-source",
          "Incomplete source range",
          "",
          offset,
        );
      supply(bytes);
    }
  }
}

function requestedRange(error: DocumentError): {
  offset: number;
  length: number;
} {
  const marker = error.part.indexOf(":");
  if (marker > 0) {
    return {
      offset: Number(error.part.slice(0, marker)),
      length: Number(error.part.slice(marker + 1)),
    };
  }
  return { offset: error.offset, length: Number(error.part) };
}
