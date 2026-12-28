import { shallowEqual } from "@wasmoffice/web-core/editor-store";
import { messages } from "./messages.js";
import type {
  EditorHost,
  EditorMode,
  EditorOptions,
  Locale,
  MountedSnapshot,
  OwnedFile,
  Product,
  Theme,
} from "./types.js";

export type LeaveChoice = "save" | "discard" | "cancel";
export interface LeaveDialog {
  readonly kind: "draft" | "unsaved";
  readonly canSave: boolean;
}
export interface OutputProgress {
  readonly done: number;
  readonly total: number;
  readonly format: "JPEG" | "PNG";
}
type Feedback =
  | {
      kind: "output";
      destination: "host" | "download";
      pages?: OutputProgress | undefined;
    }
  | { kind: "previousCleanup"; detail: string }
  | { kind: "compositionText" | "modified" | "cancel" };

export function feedbackMessage(
  locale: Locale,
  feedback: Feedback | undefined,
): string {
  if (!feedback) return "";
  const t = messages(locale);
  if (feedback.kind === "previousCleanup")
    return `${t.previousCleanup}: ${feedback.detail}`;
  if (feedback.kind !== "output") return t[feedback.kind];
  const { pages, destination } = feedback;
  const saved = destination === "host";
  if (!pages) return saved ? t.outputSaved : t.generated;
  return (saved ? t.imageSavedProgress : t.imageGeneratedProgress)
    .replace("{done}", String(pages.done))
    .replace("{total}", String(pages.total))
    .replace("{format}", pages.format);
}

export interface UiSnapshot<E extends EditorHost = EditorHost> {
  readonly file: OwnedFile<E> | undefined;
  readonly document: MountedSnapshot | undefined;
  readonly name: string;
  readonly saving: boolean;
  readonly loading: boolean;
  readonly theme: Theme;
  readonly locale: Locale;
  readonly mode: EditorMode;
  readonly feedback: Feedback | undefined;
  readonly message: string;
  readonly error: string;
  readonly dialog: LeaveDialog | undefined;
}

export interface InspectorTask {
  readonly id: string;
  readonly documentId: string | undefined;
  readonly selection: Promise<unknown> | undefined;
  readonly findFocus: number;
}

export function interactionLock(state: UiSnapshot) {
  const document = state.document;
  const disabled =
    state.loading ||
    !!document?.paused ||
    !!document?.composition ||
    !!document?.dragging ||
    !!document?.closed ||
    !!document?.blocking;
  return {
    disabled,
    editDisabled:
      disabled ||
      state.mode === "view" ||
      !!state.file?.recoveryStatus?.().blocked ||
      !!document?.recoveryNeeded ||
      !!document?.readOnlyReason,
    recoveryNeeded: !!document?.recoveryNeeded,
  };
}

export function editorSlices<E extends EditorHost>(
  state: UiSnapshot<E>,
  options: EditorOptions,
  product: Product<E>,
) {
  const { document, file } = state;
  const outputMessage =
    state.feedback?.kind === "output" ? state.message : undefined;
  return {
    shell: {
      file: state.file,
      hasFile: !!state.file,
      name: state.name,
      theme: state.theme,
      locale: state.locale,
      mode: state.mode,
      loading: state.loading,
      saving: state.saving,
      dialog: state.dialog,
      slots: options.slots,
      onOpen: options.onOpen,
      onSave: options.onSave,
      commentAuthor: options.commentAuthor,
      importNotice: options.importNotice,
      onCreateEditableCopy: options.onCreateEditableCopy,
      showImportNotice: options.showImportNotice,
    },
    status: {
      recoveryBlocked: !!file?.recoveryStatus?.().blocked,
      unconfirmedEdit: !!file?.recoveryStatus?.().unconfirmed,
      page: document?.page,
      pageCount: document?.pageCount,
      zoom: document?.zoom,
      autoZoom: document?.autoZoom,
      modified: document?.modified,
      selection: product.addressStatus ? document?.selection : undefined,
      draft: document?.draft,
      recoveryNeeded: document?.recoveryNeeded,
      recoveryAttempt: document?.recoveryAttempt,
      recoveryResult: document?.recoveryResult,
      viewDegraded: document?.viewDegraded,
      viewError: document?.viewError,
      diagnostics: document?.diagnostics,
      readOnlyReason: document?.readOnlyReason,
      error: document?.error || state.error,
      outputMessage,
      message: outputMessage ? "" : state.message,
    },
    history: {
      canUndo: document?.canUndo ?? false,
      canRedo: document?.canRedo ?? false,
    },
    interactionLock: interactionLock(state),
    selectionToolbar: {
      file: state.file,
      data: state.file && product.observe?.("ribbon", state.file.editor),
    },
    catalog: {
      file: state.file,
      page: document?.page,
      pageCount: document?.pageCount,
      data: state.file && product.catalog?.(state.file.editor),
    },
  };
}

export type EditorSlices<E extends EditorHost> = ReturnType<
  typeof editorSlices<E>
> & {
  inspector: InspectorTask | undefined;
  document: UiSnapshot<E>;
};

export function reuseSlice<T extends object>(before: T, after: T): T {
  return shallowEqual(before, after) ? before : after;
}

/** Worker query fields have value semantics after structured cloning. */
export function equalProjection(before: unknown, after: unknown): boolean {
  if (Object.is(before, after)) return true;
  if (Array.isArray(before) && Array.isArray(after))
    return (
      before.length === after.length &&
      before.every((item, index) => equalProjection(item, after[index]))
    );
  if (
    !before ||
    !after ||
    typeof before !== "object" ||
    typeof after !== "object" ||
    Object.getPrototypeOf(before) !== Object.prototype ||
    Object.getPrototypeOf(after) !== Object.prototype
  )
    return false;
  const keys = Object.keys(before);
  return (
    keys.length === Object.keys(after).length &&
    keys.every(
      (key) =>
        Object.hasOwn(after, key) &&
        equalProjection(Reflect.get(before, key), Reflect.get(after, key)),
    )
  );
}
