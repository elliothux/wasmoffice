import { randomBytes } from "node:crypto";
import {
  link,
  lstat,
  open as fsOpen,
  realpath,
  rename,
  stat,
  unlink,
  type FileHandle,
} from "node:fs/promises";
import { basename, dirname, join } from "node:path";
import { DocumentError } from "@wasmoffice/wasm";
import {
  abortedError,
  checkAborted,
  resolveLocalPath,
  type ImportedSourceIdentity,
  type NodeSaveOptions,
  type NodeSaveTarget,
  type SaveDestinationSnapshot,
  type SourceFileIdentity,
  type StatSnapshot,
} from "./io.js";

const webAbortTimeoutMs = 2_000;

function abortWriterWithTimeout(
  writer: WritableStreamDefaultWriter<Uint8Array>,
  reason: unknown,
): Promise<void> {
  const abortPromise = writer.abort(reason).catch(() => undefined);
  return new Promise<void>((resolveAbort) => {
    // Keep the event loop alive until the bounded abort wait settles so
    // standalone Node callers always receive the rejection and can clean up.
    const timer = setTimeout(resolveAbort, webAbortTimeoutMs);
    void abortPromise.finally(() => {
      clearTimeout(timer);
      resolveAbort();
    });
  });
}

function isWebWritableStream(
  target: NodeSaveTarget,
): target is WritableStream<Uint8Array> {
  return typeof (target as WritableStream<Uint8Array>).getWriter === "function";
}

export interface NodeStreamChunk {
  readonly offset?: string | number;
  readonly bytes: Uint8Array;
  readonly more: boolean;
  readonly validated: boolean;
  readonly host?: boolean;
}

export function assertValidStreamChunk(
  chunk: NodeStreamChunk,
  expectedOffset: number,
): number {
  if (chunk.host === true) {
    throw new DocumentError(
      "unsupported-operation",
      "External host media streams are not supported in Node saves",
      "",
      -1,
      "save",
    );
  }
  if (
    chunk.offset !== undefined &&
    String(chunk.offset) !== String(expectedOffset)
  ) {
    throw new DocumentError(
      "invalid-operation",
      `Out-of-order stream chunk offset: expected ${expectedOffset}, got ${String(chunk.offset)}`,
      "",
      expectedOffset,
      "save",
    );
  }
  return expectedOffset + chunk.bytes.byteLength;
}

function raceWithAbort<T>(
  promise: Promise<T>,
  signal?: AbortSignal,
): Promise<T> {
  if (!signal) return promise;
  if (signal.aborted) return Promise.reject(abortedError());
  return new Promise<T>((resolvePromise, rejectPromise) => {
    const onAbort = () => rejectPromise(abortedError());
    signal.addEventListener("abort", onAbort, { once: true });
    promise.then(
      (value) => {
        signal.removeEventListener("abort", onAbort);
        resolvePromise(value);
      },
      (error) => {
        signal.removeEventListener("abort", onAbort);
        rejectPromise(error);
      },
    );
  });
}

function waitForDrain(
  target: NodeJS.WritableStream,
  getError: () => unknown,
  destroyForAbort: (err: DocumentError) => void,
  signal?: AbortSignal,
): Promise<void> {
  return new Promise<void>((resolveDrain, rejectDrain) => {
    const pendingError = getError();
    if (pendingError !== null) {
      rejectDrain(pendingError);
      return;
    }
    const maybeDestroyed = target as NodeJS.WritableStream & {
      destroyed?: boolean;
      writableEnded?: boolean;
    };
    if (signal?.aborted) {
      const err = abortedError();
      destroyForAbort(err);
      rejectDrain(err);
      return;
    }
    if (maybeDestroyed.destroyed || maybeDestroyed.writableEnded) {
      rejectDrain(
        new DocumentError(
          "save-failed",
          "Destination stream closed before drain completed",
          "",
          -1,
          "save",
        ),
      );
      return;
    }
    const cleanup = () => {
      target.off("drain", onDrain);
      target.off("close", onClose);
      target.off("error", onError);
      signal?.removeEventListener("abort", onAbort);
    };
    const onDrain = () => {
      cleanup();
      const err = getError();
      if (err !== null) rejectDrain(err);
      else resolveDrain();
    };
    const onClose = () => {
      cleanup();
      rejectDrain(
        getError() ??
          new DocumentError(
            "save-failed",
            "Destination stream closed before drain completed",
            "",
            -1,
            "save",
          ),
      );
    };
    const onError = (err: unknown) => {
      cleanup();
      rejectDrain(err);
    };
    const onAbort = () => {
      cleanup();
      const err = abortedError();
      destroyForAbort(err);
      rejectDrain(err);
    };
    target.once("drain", onDrain);
    target.once("close", onClose);
    target.once("error", onError);
    signal?.addEventListener("abort", onAbort, { once: true });
  });
}

export async function writeChunksToTarget(
  pullChunk: () => Promise<NodeStreamChunk>,
  cancelStream: () => Promise<void>,
  target: NodeSaveTarget,
  signal?: AbortSignal,
): Promise<void> {
  if (isWebWritableStream(target)) {
    let writer: WritableStreamDefaultWriter<Uint8Array> | undefined;
    let written = 0;
    try {
      writer = target.getWriter();
      while (true) {
        checkAborted(signal);
        const chunk = await pullChunk();
        checkAborted(signal);
        written = assertValidStreamChunk(chunk, written);
        if (chunk.bytes.byteLength > 0) {
          await raceWithAbort(writer.ready, signal);
          checkAborted(signal);
          await raceWithAbort(writer.write(chunk.bytes), signal);
        }
        if (!chunk.more) {
          if (!chunk.validated) {
            throw new DocumentError(
              "invalid-operation",
              "Save was not validated",
              "",
              -1,
              "save",
            );
          }
          break;
        }
      }
      checkAborted(signal);
      await raceWithAbort(writer.close(), signal);
    } catch (error) {
      await cancelStream().catch(() => undefined);
      if (writer) {
        await abortWriterWithTimeout(writer, error);
      }
      throw error;
    } finally {
      if (writer) {
        try {
          writer.releaseLock();
        } catch {
          // Ignore lock release failure after stream termination.
        }
      }
    }
    return;
  }

  let streamError: unknown = null;
  let written = 0;
  let wroteAny = false;
  let lateErrorGuardAttached = false;
  const onError = (err: unknown) => {
    streamError = err;
  };
  const destroyForAbort = (err: DocumentError) => {
    const destroyable = target as { destroy?: (reason?: Error) => void };
    if (typeof destroyable.destroy !== "function") return;
    if (!lateErrorGuardAttached) {
      lateErrorGuardAttached = true;
      const ignoreLateError = () => undefined;
      target.once("error", ignoreLateError);
      target.once("close", () => {
        target.off("error", ignoreLateError);
      });
    }
    destroyable.destroy(err);
  };
  target.on("error", onError);
  try {
    while (true) {
      checkAborted(signal);
      if (streamError !== null) throw streamError;
      const nodeTarget = target as NodeJS.WritableStream & {
        destroyed?: boolean;
        writableEnded?: boolean;
      };
      if (nodeTarget.destroyed || nodeTarget.writableEnded) {
        throw new DocumentError(
          "save-failed",
          "Destination stream is already closed",
          "",
          -1,
          "save",
        );
      }
      const chunk = await pullChunk();
      checkAborted(signal);
      written = assertValidStreamChunk(chunk, written);
      if (chunk.bytes.byteLength > 0) {
        wroteAny = true;
        const ok = target.write(chunk.bytes);
        if (!ok) {
          await waitForDrain(
            target,
            () => streamError,
            destroyForAbort,
            signal,
          );
        }
        if (streamError !== null) throw streamError;
      }
      if (!chunk.more) {
        if (!chunk.validated) {
          throw new DocumentError(
            "invalid-operation",
            "Save was not validated",
            "",
            -1,
            "save",
          );
        }
        break;
      }
    }
    await new Promise<void>((resolveEnd, rejectEnd) => {
      if (signal?.aborted) {
        const err = abortedError();
        destroyForAbort(err);
        rejectEnd(err);
        return;
      }
      if (streamError !== null) {
        rejectEnd(streamError);
        return;
      }
      const nodeEndTarget = target as NodeJS.WritableStream & {
        destroyed?: boolean;
        writableEnded?: boolean;
        writableFinished?: boolean;
        destroy?: (reason?: Error) => void;
      };
      if (nodeEndTarget.destroyed || nodeEndTarget.writableEnded) {
        rejectEnd(
          new DocumentError(
            "save-failed",
            "Destination stream closed before finish",
            "",
            -1,
            "save",
          ),
        );
        return;
      }
      const cleanup = () => {
        target.off("finish", onFinish);
        target.off("close", onClose);
        target.off("error", onEndError);
        signal?.removeEventListener("abort", onAbort);
      };
      const onFinish = () => {
        cleanup();
        resolveEnd();
      };
      const onClose = () => {
        cleanup();
        if (streamError !== null) {
          rejectEnd(streamError);
        } else if (nodeEndTarget.writableFinished === true) {
          resolveEnd();
        } else {
          rejectEnd(
            new DocumentError(
              "save-failed",
              "Destination stream closed before finish",
              "",
              -1,
              "save",
            ),
          );
        }
      };
      const onEndError = (err: unknown) => {
        cleanup();
        rejectEnd(err);
      };
      const onAbort = () => {
        cleanup();
        const err = abortedError();
        destroyForAbort(err);
        rejectEnd(err);
      };
      target.once("finish", onFinish);
      target.once("close", onClose);
      target.once("error", onEndError);
      signal?.addEventListener("abort", onAbort, { once: true });
      target.end();
    });
  } catch (error) {
    if (
      wroteAny &&
      error instanceof DocumentError &&
      error.code === "aborted"
    ) {
      destroyForAbort(error);
    }
    await cancelStream().catch(() => undefined);
    throw error;
  } finally {
    target.off("error", onError);
  }
}

function isEnoent(error: unknown): boolean {
  return (
    typeof error === "object" &&
    error !== null &&
    "code" in error &&
    (error as NodeJS.ErrnoException).code === "ENOENT"
  );
}

function isEloop(error: unknown): boolean {
  return (
    typeof error === "object" &&
    error !== null &&
    "code" in error &&
    (error as NodeJS.ErrnoException).code === "ELOOP"
  );
}

function isEexist(error: unknown): boolean {
  return (
    typeof error === "object" &&
    error !== null &&
    "code" in error &&
    (error as NodeJS.ErrnoException).code === "EEXIST"
  );
}

function importedSourceError(destPath: string): DocumentError {
  return new DocumentError(
    "invalid-source",
    `Refusing to overwrite imported markup source: ${destPath}`,
    "",
    -1,
    "save",
    { resource: destPath },
  );
}

async function resolveDestRealPath(destPath: string): Promise<string | null> {
  try {
    return await realpath(destPath);
  } catch (error) {
    if (!isEnoent(error) && !isEloop(error)) throw error;
    if (isEloop(error)) return null;
  }
  try {
    const parentReal = await realpath(dirname(destPath));
    return join(parentReal, basename(destPath));
  } catch (error) {
    if (isEnoent(error) || isEloop(error)) return null;
    throw error;
  }
}

async function assertNotImportedSource(
  destPath: string,
  importedSource: ImportedSourceIdentity,
): Promise<void> {
  if (importedSource.path !== "" && destPath === importedSource.path) {
    throw importedSourceError(destPath);
  }
  const destRealPath = await resolveDestRealPath(destPath);
  if (
    destRealPath !== null &&
    importedSource.realPath !== "" &&
    destRealPath === importedSource.realPath
  ) {
    throw importedSourceError(destPath);
  }
  if (destRealPath !== null) {
    try {
      const targetInfo = await stat(destPath);
      if (
        targetInfo.dev === importedSource.dev &&
        targetInfo.ino === importedSource.ino
      ) {
        throw importedSourceError(destPath);
      }
    } catch (error) {
      if (!isEnoent(error) && !isEloop(error)) throw error;
    }
  }
}

export interface SaveCommitResult {
  readonly destPath: string;
  readonly committed: StatSnapshot;
}

function snapshotsMatch(
  a: StatSnapshot | null,
  b: StatSnapshot | null,
): boolean {
  if (a === null || b === null) return a === b;
  return (
    a.dev === b.dev &&
    a.ino === b.ino &&
    a.mtimeMs === b.mtimeMs &&
    a.size === b.size
  );
}

async function inspectDestination(
  destPath: string,
): Promise<StatSnapshot | null> {
  try {
    const info = await lstat(destPath);
    if (info.isSymbolicLink()) {
      throw new DocumentError(
        "invalid-source",
        `Refusing to overwrite symlink destination: ${destPath}`,
        "",
        -1,
        "save",
        { resource: destPath },
      );
    }
    if (!info.isFile()) {
      throw new DocumentError(
        "invalid-source",
        `Destination path is not a regular file: ${destPath}`,
        "",
        -1,
        "save",
        { resource: destPath },
      );
    }
    return {
      dev: info.dev,
      ino: info.ino,
      mtimeMs: info.mtimeMs,
      size: info.size,
    };
  } catch (error) {
    if (isEnoent(error)) return null;
    throw error;
  }
}

export async function validateSaveDestination(
  destInput: string | URL,
  overwrite: boolean,
  sourceIdentity?: SourceFileIdentity,
  savedIdentities?: ReadonlyMap<string, StatSnapshot>,
  importedSourceIdentity?: ImportedSourceIdentity,
): Promise<SaveDestinationSnapshot> {
  const destPath = resolveLocalPath(destInput);
  if (importedSourceIdentity !== undefined) {
    await assertNotImportedSource(destPath, importedSourceIdentity);
  }
  const existing = await inspectDestination(destPath);
  if (existing !== null && !overwrite) {
    const err = new Error(
      `EEXIST: file already exists, save '${destPath}'`,
    ) as NodeJS.ErrnoException;
    err.code = "EEXIST";
    throw err;
  }
  const lastSaved = savedIdentities?.get(destPath);
  if (lastSaved !== undefined) {
    if (existing === null || !snapshotsMatch(existing, lastSaved)) {
      throw new DocumentError(
        "conflict",
        `Destination file changed since last save: ${destPath}`,
        "",
        -1,
        "save",
        { resource: destPath },
      );
    }
    return { destPath, existing };
  }
  if (sourceIdentity !== undefined) {
    if (existing === null && destPath === sourceIdentity.path) {
      throw new DocumentError(
        "conflict",
        `Source file was deleted since open: ${destPath}`,
        "",
        -1,
        "save",
        { resource: destPath },
      );
    }
    if (
      existing !== null &&
      (destPath === sourceIdentity.path ||
        (existing.dev === sourceIdentity.dev &&
          existing.ino === sourceIdentity.ino)) &&
      !snapshotsMatch(existing, sourceIdentity)
    ) {
      throw new DocumentError(
        "conflict",
        `Source file changed since open: ${destPath}`,
        "",
        -1,
        "save",
        { resource: destPath },
      );
    }
  }
  return { destPath, existing };
}

export async function saveChunksAtomically(
  destination: SaveDestinationSnapshot,
  pullChunk: () => Promise<NodeStreamChunk>,
  cancelStream: () => Promise<void>,
  options?: NodeSaveOptions,
): Promise<SaveCommitResult> {
  const overwrite = options?.overwrite ?? false;
  const { destPath, existing } = destination;
  let handle: FileHandle | undefined;
  let tmpCreated = false;
  let committed = false;
  let tmpPath = "";
  try {
    checkAborted(options?.signal);
    const dir = dirname(destPath);
    tmpPath = join(
      dir,
      `.wasmoffice-${process.pid}-${randomBytes(8).toString("hex")}.tmp`,
    );
    handle = await fsOpen(tmpPath, "wx", 0o600);
    tmpCreated = true;
    let totalWritten = 0;
    while (true) {
      checkAborted(options?.signal);
      const chunk = await pullChunk();
      checkAborted(options?.signal);
      totalWritten = assertValidStreamChunk(chunk, totalWritten);
      if (chunk.bytes.byteLength > 0) {
        let written = 0;
        while (written < chunk.bytes.byteLength) {
          checkAborted(options?.signal);
          const result = await handle.write(
            chunk.bytes,
            written,
            chunk.bytes.byteLength - written,
          );
          written += result.bytesWritten;
        }
      }
      if (!chunk.more) {
        if (!chunk.validated) {
          throw new DocumentError(
            "invalid-operation",
            "Save was not validated",
            "",
            -1,
            "save",
          );
        }
        break;
      }
    }
    await handle.sync();
    const info = await handle.stat();
    const committedSnapshot: StatSnapshot = {
      dev: info.dev,
      ino: info.ino,
      mtimeMs: info.mtimeMs,
      size: info.size,
    };
    await handle.close();
    handle = undefined;

    checkAborted(options?.signal);
    if (overwrite && existing !== null) {
      // Best-effort pre-rename check: portable Node.js lacks atomic CAS rename, so a
      // final-window external replacement or same-size mtime-preserved write cannot be ruled out.
      const current = await inspectDestination(destPath);
      if (!snapshotsMatch(existing, current)) {
        throw new DocumentError(
          "conflict",
          `Destination file changed concurrently during save: ${destPath}`,
          "",
          -1,
          "save",
          { resource: destPath },
        );
      }
      checkAborted(options?.signal);
      await rename(tmpPath, destPath);
      committed = true;
    } else {
      try {
        await link(tmpPath, destPath);
      } catch (error) {
        if (overwrite && isEexist(error)) {
          throw new DocumentError(
            "conflict",
            `Destination file was created concurrently during save: ${destPath}`,
            "",
            -1,
            "save",
            { resource: destPath },
          );
        }
        throw error;
      }
      committed = true;
      await unlink(tmpPath).catch(() => undefined);
    }
    return { destPath, committed: committedSnapshot };
  } catch (error) {
    await cancelStream().catch(() => undefined);
    if (handle) {
      await handle.close().catch(() => undefined);
    }
    if (tmpCreated && !committed && tmpPath) {
      await unlink(tmpPath).catch(() => undefined);
    }
    throw error;
  }
}
