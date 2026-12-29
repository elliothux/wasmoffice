import {
  createReactBridge,
  type ReactBridgeHandle,
} from "@wasmoffice/react/bridge";
import {
  ExternalImportNoticeDialog,
  type CreateEditableCopyHandler,
  type ExternalImportNoticeDialogProps,
} from "@wasmoffice/ui/import-notice";
import type { ExternalImportNotice } from "@wasmoffice/ui/import-notice-model";
import {
  isElementLocale,
  isElementTheme,
  normalizeLocale,
  type ElementLocale,
  type ElementTheme,
  type Theme,
} from "./types.js";

export const DEFAULT_IMPORT_DIALOG_TAG_NAME = "wasmoffice-import-dialog";

const IMPORT_DIALOG_OBSERVED_ATTRIBUTES = [
  "open",
  "locale",
  "theme",
  "creating-copy",
  "action-label",
  "pending-label",
  "copy-error",
] as const;

const DIALOG_SHADOW_STYLE = `:host { display: block; }`;

/**
 * Standalone `<wasmoffice-import-dialog>` Custom Element wrapping
 * `ExternalImportNoticeDialog` inside an open ShadowRoot.
 */
export class WasmOfficeImportDialogElement extends HTMLElement {
  static readonly observedAttributes = IMPORT_DIALOG_OBSERVED_ATTRIBUTES;

  private readonly shadow: ShadowRoot;
  private readonly mountPoint: HTMLDivElement;
  private bridge: ReactBridgeHandle<ExternalImportNoticeDialogProps> | null =
    null;
  private disconnectToken = 0;

  private noticeValue: ExternalImportNotice | undefined;
  private openValue: boolean | undefined;
  private creatingCopyValue: boolean | undefined;
  private actionLabelValue: string | undefined;
  private pendingLabelValue: string | undefined;
  private copyErrorValue: string | undefined;
  private onOpenChangeValue: ((open: boolean) => void) | undefined;
  private onCreateEditableCopyValue: CreateEditableCopyHandler | undefined;
  private onCreateEditableCopyErrorValue:
    ((error: unknown) => void) | undefined;

  constructor() {
    super();
    this.shadow = this.shadowRoot ?? this.attachShadow({ mode: "open" });
    const style = this.ownerDocument.createElement("style");
    style.textContent = DIALOG_SHADOW_STYLE;
    this.mountPoint = this.ownerDocument.createElement("div");
    this.shadow.replaceChildren(style, this.mountPoint);
  }

  get notice(): ExternalImportNotice | undefined {
    return this.noticeValue;
  }
  set notice(value: ExternalImportNotice | undefined) {
    this.noticeValue = value;
    this.syncRender();
  }

  get open(): boolean {
    return this.openValue ?? this.hasAttribute("open");
  }
  set open(value: boolean) {
    this.openValue = value;
    this.syncRender();
  }

  get locale(): ElementLocale {
    const raw = this.getAttribute("locale");
    return raw && isElementLocale(raw) ? raw : "en";
  }
  set locale(value: ElementLocale) {
    this.setAttribute("locale", value);
  }

  get theme(): ElementTheme {
    const raw = this.getAttribute("theme");
    return raw && isElementTheme(raw) ? raw : "light";
  }
  set theme(value: ElementTheme) {
    this.setAttribute("theme", value);
  }

  get creatingCopy(): boolean {
    return this.creatingCopyValue ?? this.hasAttribute("creating-copy");
  }
  set creatingCopy(value: boolean | undefined) {
    this.creatingCopyValue = value;
    this.syncRender();
  }

  get actionLabel(): string | undefined {
    return (
      this.actionLabelValue ?? this.getAttribute("action-label") ?? undefined
    );
  }
  set actionLabel(value: string | undefined) {
    this.actionLabelValue = value;
    this.syncRender();
  }

  get pendingLabel(): string | undefined {
    return (
      this.pendingLabelValue ?? this.getAttribute("pending-label") ?? undefined
    );
  }
  set pendingLabel(value: string | undefined) {
    this.pendingLabelValue = value;
    this.syncRender();
  }

  get copyError(): string | undefined {
    return this.copyErrorValue ?? this.getAttribute("copy-error") ?? undefined;
  }
  set copyError(value: string | undefined) {
    this.copyErrorValue = value;
    this.syncRender();
  }

  get onOpenChange(): ((open: boolean) => void) | undefined {
    return this.onOpenChangeValue;
  }
  set onOpenChange(value: ((open: boolean) => void) | undefined) {
    this.onOpenChangeValue = value;
    this.syncRender();
  }

  get onCreateEditableCopy(): CreateEditableCopyHandler | undefined {
    return this.onCreateEditableCopyValue;
  }
  set onCreateEditableCopy(value: CreateEditableCopyHandler | undefined) {
    this.onCreateEditableCopyValue = value;
    this.syncRender();
  }

  get onCreateEditableCopyError(): ((error: unknown) => void) | undefined {
    return this.onCreateEditableCopyErrorValue;
  }
  set onCreateEditableCopyError(value: ((error: unknown) => void) | undefined) {
    this.onCreateEditableCopyErrorValue = value;
    this.syncRender();
  }

  connectedCallback(): void {
    this.disconnectToken++;
    this.syncRender();
  }

  disconnectedCallback(): void {
    const token = ++this.disconnectToken;
    queueMicrotask(() => {
      if (this.isConnected || token !== this.disconnectToken) return;
      this.unmountBridge();
    });
  }

  attributeChangedCallback(
    name: string,
    oldValue: string | null,
    newValue: string | null,
  ): void {
    if (oldValue === newValue) return;
    if (name === "open") {
      this.openValue = undefined;
    } else if (name === "creating-copy") {
      this.creatingCopyValue = undefined;
    }
    this.syncRender();
  }

  private resolveTheme(): Theme {
    const raw = this.getAttribute("theme");
    if (raw === "dark") return "dark";
    if (raw === "system") {
      if (
        typeof window !== "undefined" &&
        typeof window.matchMedia === "function" &&
        window.matchMedia("(prefers-color-scheme: dark)").matches
      ) {
        return "dark";
      }
    }
    return "light";
  }

  private unmountBridge(): void {
    this.bridge?.unmount();
    this.bridge = null;
  }

  private syncRender(): void {
    if (!this.isConnected) return;
    const notice = this.noticeValue;
    if (!notice) {
      this.unmountBridge();
      return;
    }
    if (!this.bridge) {
      this.bridge = createReactBridge(
        this.mountPoint,
        ExternalImportNoticeDialog,
      );
    }
    const controlledCreatingCopy =
      this.creatingCopyValue !== undefined
        ? this.creatingCopyValue
        : this.hasAttribute("creating-copy")
          ? true
          : undefined;
    const handleOpenChange = (next: boolean): void => {
      this.openValue = next;
      this.dispatchEvent(
        new CustomEvent<{ readonly open: boolean }>("wasmoffice-open-change", {
          detail: { open: next },
          bubbles: false,
          composed: false,
        }),
      );
      this.onOpenChangeValue?.(next);
      this.syncRender();
    };
    const handleCreateCopy: CreateEditableCopyHandler = (activeNotice) => {
      this.dispatchEvent(
        new CustomEvent<{ readonly notice: ExternalImportNotice }>(
          "wasmoffice-create-editable-copy",
          {
            detail: { notice: activeNotice },
            bubbles: false,
            composed: false,
          },
        ),
      );
      return this.onCreateEditableCopyValue?.(activeNotice);
    };
    this.bridge.render({
      notice,
      open: this.open,
      onOpenChange: handleOpenChange,
      locale: normalizeLocale(this.getAttribute("locale")),
      theme: this.resolveTheme(),
      creatingCopy: controlledCreatingCopy,
      actionLabel: this.actionLabel,
      pendingLabel: this.pendingLabel,
      copyError: this.copyError,
      onCreateEditableCopyError: this.onCreateEditableCopyErrorValue,
      portalContainer: this.shadow,
      onCreateEditableCopy: handleCreateCopy,
    });
  }
}

export function registerWasmOfficeImportDialog(
  tagName: string = DEFAULT_IMPORT_DIALOG_TAG_NAME,
): typeof WasmOfficeImportDialogElement {
  if (typeof customElements !== "undefined" && !customElements.get(tagName)) {
    customElements.define(tagName, WasmOfficeImportDialogElement);
  }
  return WasmOfficeImportDialogElement;
}

declare global {
  interface HTMLElementTagNameMap {
    "wasmoffice-import-dialog": WasmOfficeImportDialogElement;
  }
}
