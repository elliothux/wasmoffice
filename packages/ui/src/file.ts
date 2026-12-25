import { documentFailure } from "@wasmoffice/web-core/connection";
import { DocumentError } from "@wasmoffice/wasm/abi/session";
import { openHttpRange } from "@wasmoffice/wasm/range-source";
import { computeBytesDigest } from "@wasmoffice/web-core/reveal";
import type { EditorOutput } from "@wasmoffice/web-core/editor-state";
import type {
  OfficeDocument,
  OwnedFile,
  ResolvedDocumentInput,
  SavedDocument,
} from "./types.js";

const maxDigestFileBytes = 16 * 1024 * 1024;

export function checkDocumentInput(
  document: OfficeDocument | File,
  fileLimit: number,
  byteLimit: number,
): void {
  const fromFile = document instanceof File;
  const size = fromFile ? document.size : (document.bytes?.length ?? 0);
  if (size > (fromFile ? fileLimit : byteLimit))
    throw new Error("Document input exceeds budget");
}

export async function resolveDocumentInput(
  document: OfficeDocument | File,
  fileLimit: number,
  byteLimit: number,
  signal: AbortSignal,
  pinned?: ResolvedDocumentInput,
  initialBytes?: Uint8Array,
): Promise<ResolvedDocumentInput> {
  if (pinned) {
    return pinned;
  }
  if (document instanceof File) {
    if (document.size > byteLimit) {
      return { source: document, ranged: document };
    }
    const bytes = (await readFile(document, signal)).slice();
    const contentVersion =
      bytes.byteLength <= maxDigestFileBytes
        ? await computeBytesDigest(bytes)
        : undefined;
    signal.throwIfAborted();
    return {
      source: bytes,
      bytes,
      originalBytes: bytes,
      ...(contentVersion !== undefined ? { contentVersion } : {}),
    };
  }
  if (document.url === undefined) {
    const bytes = initialBytes ?? document.bytes?.slice();
    if (!bytes) return { source: undefined };
    const contentVersion = await computeBytesDigest(bytes);
    signal.throwIfAborted();
    return {
      source: bytes,
      bytes,
      originalBytes: bytes,
      contentVersion,
    };
  }
  const remote = await openHttpRange(
    document.url,
    fileLimit,
    byteLimit,
    signal,
  );
  if (remote instanceof Uint8Array) {
    const snapshot = remote.slice();
    const contentVersion = await computeBytesDigest(snapshot);
    signal.throwIfAborted();
    return {
      source: snapshot,
      bytes: snapshot,
      originalBytes: snapshot,
      contentVersion,
    };
  }
  return { source: remote, ranged: remote };
}

export class ConfirmedFile {
  private checkpoint:
    { source: Blob; identity: Omit<SavedDocument, "bytes"> } | undefined;

  open(file: OwnedFile, document: OfficeDocument | File): void {
    this.clear();
    const copy = file.recoveryStatus?.().copy;
    if (copy) {
      this.checkpoint = {
        source: copy.source,
        identity: {
          documentId: file.editor.getSnapshot().documentId,
          revision: copy.revision,
          format: file.format,
          name: copy.name,
        },
      };
      return;
    }
    if (file.imported) return;
    const bytes =
      document instanceof File
        ? undefined
        : (file.originalBytes ?? document.bytes);
    const source =
      document instanceof File
        ? document
        : bytes
          ? nativeBlob(bytes)
          : undefined;
    if (!source) return;
    const { documentId, revision } = file.editor.getSnapshot();
    this.checkpoint = {
      source,
      identity: {
        documentId,
        revision,
        format: file.format,
        name: file.originalName,
      },
    };
  }

  remember(output: EditorOutput, name: string): void {
    const {
      bytes,
      blob,
      stream: _stream,
      fileHandle: _handle,
      ...identity
    } = output;
    this.checkpoint = {
      source: blob ?? nativeBlob(bytes),
      identity: { ...identity, name },
    };
  }

  get available(): boolean {
    return this.checkpoint !== undefined;
  }

  async read(): Promise<SavedDocument> {
    if (!this.checkpoint)
      throw new Error("No confirmed native snapshot is available");
    const { source, identity } = this.checkpoint;
    const name = identity.name.replace(/(\.[^.]+)?$/, "-recovery$1");
    if (source.size > 32 * 1024 * 1024)
      return Object.freeze({
        ...identity,
        name,
        bytes: new Uint8Array(),
        blob: source,
      });
    return Object.freeze({
      ...identity,
      name,
      bytes: new Uint8Array(await source.arrayBuffer()),
    });
  }

  clear(): void {
    this.checkpoint = undefined;
  }
}

function nativeBlob(bytes: Uint8Array): Blob {
  const source =
    bytes.buffer instanceof ArrayBuffer
      ? new Uint8Array(bytes.buffer, bytes.byteOffset, bytes.byteLength)
      : new Uint8Array(bytes);
  return new Blob([source]);
}

const markupFileNamePattern = /\.(md|markdown|html|htm)$/i;

export function isMarkupFileName(name: string): boolean {
  return markupFileNamePattern.test(name);
}

export function importedDocxName(name: string): string {
  if (isMarkupFileName(name)) {
    return name.replace(markupFileNamePattern, ".docx");
  }
  return /\.docx$/i.test(name) ? name : `${name}.docx`;
}

export function exportedFileName(name: string, kind: string): string {
  const extension =
    kind === "html" || kind === "png"
      ? kind
      : kind === "markdown"
        ? "md"
        : kind === "jpeg"
          ? "jpg"
          : kind.startsWith("csv")
            ? "csv"
            : "pdf";
  return name.replace(/\.[^.]*$/, "") + "." + extension;
}

/** FileReader supplies cancellation before a candidate Worker exists. */
export function readFile(file: File, signal: AbortSignal): Promise<Uint8Array> {
  signal.throwIfAborted();
  const reader = new FileReader();
  const { promise, resolve, reject } = Promise.withResolvers<Uint8Array>();
  const abort = () => {
    reader.abort();
    reject(signal.reason);
  };
  reader.onload = () => {
    if (reader.result instanceof ArrayBuffer)
      resolve(new Uint8Array(reader.result));
    else reject(new Error("File did not produce binary data"));
  };
  reader.onerror = () =>
    reject(reader.error ?? new Error("File reading failed"));
  reader.onabort = () =>
    reject(
      signal.reason ?? new DOMException("Opening cancelled", "AbortError"),
    );
  signal.addEventListener("abort", abort, { once: true });
  try {
    if (signal.aborted) abort();
    else reader.readAsArrayBuffer(file);
  } catch (error) {
    reject(error);
  }
  return promise
    .catch((error: unknown) => {
      signal.throwIfAborted();
      throw documentFailure("input", error);
    })
    .finally(() => {
      signal.removeEventListener("abort", abort);
      reader.onload = reader.onerror = reader.onabort = null;
    });
}

export async function openWithPassword(
  parent: HTMLElement,
  format: "PDF" | "DOCX",
  chinese: boolean,
  signal: AbortSignal,
  open: (password: string | undefined) => Promise<unknown>,
): Promise<void> {
  let password: string | undefined;
  for (;;) {
    signal.throwIfAborted();
    try {
      await open(password);
      return;
    } catch (error) {
      if (
        !(error instanceof DocumentError) ||
        error.code !== `${format.toLowerCase()}-password-required`
      )
        throw error;
      password = await filePassword(
        parent,
        format,
        chinese,
        password !== undefined,
        signal,
      );
    }
  }
}

function filePassword(
  parent: HTMLElement,
  format: "PDF" | "DOCX",
  chinese: boolean,
  retry: boolean,
  signal: AbortSignal,
): Promise<string> {
  signal.throwIfAborted();
  const document = parent.ownerDocument;
  const dialog = document.createElement("dialog");
  dialog.className = "wasmoffice-dialog wasmoffice-password-dialog";
  dialog.setAttribute("role", "dialog");
  dialog.setAttribute("aria-modal", "true");
  const form = document.createElement("form");
  const title = document.createElement("p");
  title.className = "wasmoffice-dialog-title";
  title.textContent = chinese ? `解锁 ${format}` : `Unlock ${format}`;
  dialog.setAttribute("aria-label", title.textContent);
  form.append(title);
  if (retry) {
    const error = document.createElement("p");
    error.setAttribute("role", "alert");
    error.textContent = chinese
      ? "密码不正确，请重试。"
      : "Incorrect password. Try again.";
    form.append(error);
  }
  const label = document.createElement("label");
  label.textContent = chinese ? "密码 " : "Password ";
  const input = document.createElement("input");
  input.type = "password";
  input.autofocus = true;
  input.autocomplete = "off";
  input.maxLength = format === "PDF" ? 127 : 255;
  label.append(input);
  const actions = document.createElement("div");
  actions.className = "wasmoffice-dialog-actions";
  const cancel = document.createElement("button");
  cancel.type = "button";
  cancel.textContent = chinese ? "取消" : "Cancel";
  const submit = document.createElement("button");
  submit.type = "submit";
  submit.textContent = chinese ? "解锁" : "Unlock";
  actions.append(cancel, submit);
  form.append(label, actions);
  dialog.append(form);
  parent.append(dialog);
  return new Promise((resolve, reject) => {
    let settled = false;
    const cleanup = () => {
      signal.removeEventListener("abort", abort);
      dialog.removeEventListener("keydown", onKeyDown, true);
      input.value = "";
      if (dialog.open) dialog.close();
      dialog.remove();
    };
    const abort = () => {
      if (settled) return;
      settled = true;
      cleanup();
      reject(new DOMException("Opening cancelled", "AbortError"));
    };
    const onKeyDown = (event: KeyboardEvent) => {
      if (
        event.key !== "Escape" ||
        event.defaultPrevented ||
        event.isComposing ||
        event.keyCode === 229
      )
        return;
      event.preventDefault();
      event.stopPropagation();
      abort();
    };
    form.onsubmit = (event) => {
      event.preventDefault();
      if (settled) return;
      settled = true;
      const password = input.value;
      cleanup();
      resolve(password);
    };
    cancel.onclick = abort;
    dialog.oncancel = (event) => {
      event.preventDefault();
      abort();
    };
    dialog.addEventListener("keydown", onKeyDown, true);
    signal.addEventListener("abort", abort, { once: true });
    try {
      dialog.showModal();
      input.focus();
    } catch (error) {
      if (!settled) {
        settled = true;
        cleanup();
        reject(error);
      }
    }
  });
}
