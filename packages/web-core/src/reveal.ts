import type {
  DocumentLocation,
  DocumentViewPolicy,
  RevealResult,
} from "@wasmoffice/wasm/inspect";

export interface RevealOptions {
  readonly highlight?: boolean;
  readonly signal?: AbortSignal;
}

export interface RevealHostPolicy {
  readonly allowHidden: boolean;
  readonly allowComments: boolean;
  readonly allowNotes: boolean;
  readonly allowFootnotes: boolean;
  readonly allowHeadersFooters: boolean;
  readonly allowMaster: boolean;
  readonly allowDeleted: boolean;
}

export const defaultRevealHostPolicy: RevealHostPolicy = Object.freeze({
  allowHidden: false,
  allowComments: false,
  allowNotes: false,
  allowFootnotes: false,
  allowHeadersFooters: false,
  allowMaster: false,
  allowDeleted: false,
});

export function resolveRevealHostPolicy(
  policy?: Partial<RevealHostPolicy>,
): RevealHostPolicy {
  return Object.freeze({
    allowHidden: policy?.allowHidden === true,
    allowComments: policy?.allowComments === true,
    allowNotes: policy?.allowNotes === true,
    allowFootnotes: policy?.allowFootnotes === true,
    allowHeadersFooters: policy?.allowHeadersFooters === true,
    allowMaster: policy?.allowMaster === true,
    allowDeleted: policy?.allowDeleted === true,
  });
}

export function sameRevealHostPolicy(
  a: RevealHostPolicy,
  b: RevealHostPolicy,
): boolean {
  return (
    a.allowHidden === b.allowHidden &&
    a.allowComments === b.allowComments &&
    a.allowNotes === b.allowNotes &&
    a.allowFootnotes === b.allowFootnotes &&
    a.allowHeadersFooters === b.allowHeadersFooters &&
    a.allowMaster === b.allowMaster &&
    a.allowDeleted === b.allowDeleted
  );
}

export interface RevealValidationContext {
  readonly format: "docx" | "xlsx" | "pptx" | "pdf";
  readonly contentVersion?: string | undefined;
  readonly sessionId?: string | undefined;
  readonly revision: number;
  readonly initialRevision?: number | undefined;
  readonly recoveredFromJournal?: boolean | undefined;
  readonly dirty?: boolean | undefined;
  readonly allowHidden?: boolean | undefined;
  readonly allowComments?: boolean | undefined;
  readonly allowNotes?: boolean | undefined;
  readonly allowFootnotes?: boolean | undefined;
  readonly allowHeadersFooters?: boolean | undefined;
  readonly allowMaster?: boolean | undefined;
  readonly allowDeleted?: boolean | undefined;
}

export interface EffectiveRevealViewPolicy {
  readonly includeHidden: boolean;
  readonly includeComments: boolean;
  readonly includeNotes: boolean;
  readonly includeFootnotes: boolean;
  readonly includeHeadersFooters: boolean;
  readonly includeMaster: boolean;
  readonly includeDeleted: boolean;
}

export function resolveEffectiveRevealViewPolicy(
  policy: DocumentViewPolicy,
  context: Pick<
    RevealValidationContext,
    | "allowHidden"
    | "allowComments"
    | "allowNotes"
    | "allowFootnotes"
    | "allowHeadersFooters"
    | "allowMaster"
    | "allowDeleted"
  >,
): EffectiveRevealViewPolicy {
  return {
    includeHidden:
      policy.includeHidden === true && context.allowHidden === true,
    includeComments:
      policy.includeComments === true && context.allowComments === true,
    includeNotes: policy.includeNotes === true && context.allowNotes === true,
    includeFootnotes:
      policy.includeFootnotes === true && context.allowFootnotes === true,
    includeHeadersFooters:
      policy.includeHeadersFooters === true &&
      context.allowHeadersFooters === true,
    includeMaster:
      policy.includeMaster === true && context.allowMaster === true,
    includeDeleted:
      policy.includeDeleted === true && context.allowDeleted === true,
  };
}

export interface HighlightRect {
  readonly x: number;
  readonly y: number;
  readonly width: number;
  readonly height: number;
}

export function validateRevealLocation(
  location: DocumentLocation,
  context: RevealValidationContext,
): RevealResult | null {
  if (typeof location !== "object" || location === null) {
    return {
      status: "unsupported",
      reason: "Invalid document location",
    };
  }
  if (location.protocolVersion !== 1) {
    return {
      status: "unsupported",
      reason: "Unsupported document location protocol version",
      location,
    };
  }
  if (location.format !== context.format) {
    return {
      status: "unsupported",
      reason: "Document location format does not match current document",
      location,
    };
  }
  const anchor: unknown = location.anchor;
  if (typeof anchor !== "object" || anchor === null || Array.isArray(anchor)) {
    return {
      status: "unsupported",
      reason: "Missing document location anchor",
      location,
    };
  }
  if (
    "kind" in anchor &&
    anchor.kind !== undefined &&
    anchor.kind !== context.format
  ) {
    return {
      status: "unsupported",
      reason: "Document location anchor kind does not match current document",
      location,
    };
  }
  const viewPolicy: unknown = location.viewPolicy;
  if (
    typeof viewPolicy !== "object" ||
    viewPolicy === null ||
    Array.isArray(viewPolicy)
  ) {
    return {
      status: "unsupported",
      reason: "Missing document location viewPolicy",
      location,
    };
  }
  if (location.scope === "document") {
    const hasMatchingContentVersion =
      typeof location.contentVersion === "string" &&
      location.contentVersion.length > 0 &&
      typeof context.contentVersion === "string" &&
      context.contentVersion.length > 0 &&
      location.contentVersion === context.contentVersion;
    const expectedBaseline = context.initialRevision ?? 0;
    const hasValidDocumentRevision =
      location.revision === undefined ||
      (typeof location.revision === "number" &&
        Number.isSafeInteger(location.revision) &&
        location.revision === 0 &&
        location.revision === expectedBaseline);
    const revisionMatchesInitial =
      context.recoveredFromJournal !== true &&
      expectedBaseline === 0 &&
      context.revision === expectedBaseline;
    if (
      !hasMatchingContentVersion ||
      !hasValidDocumentRevision ||
      context.dirty === true ||
      !revisionMatchesInitial
    ) {
      return {
        status: "stale",
        reason: "Document content or revision no longer matches location",
        location,
      };
    }
  } else if (location.scope === "session") {
    const hasMatchingSession =
      typeof location.sessionId === "string" &&
      location.sessionId.length > 0 &&
      typeof context.sessionId === "string" &&
      context.sessionId.length > 0 &&
      location.sessionId === context.sessionId;
    const hasMatchingRevision =
      typeof location.revision === "number" &&
      Number.isFinite(location.revision) &&
      location.revision === context.revision;
    if (!hasMatchingSession || !hasMatchingRevision) {
      return {
        status: "stale",
        reason: "Session or revision no longer matches location",
        location,
      };
    }
  } else {
    return {
      status: "unsupported",
      reason: "Unsupported document location scope",
      location,
    };
  }

  const policy: DocumentViewPolicy = location.viewPolicy;
  if (
    (policy.includeHidden === true && context.allowHidden !== true) ||
    (policy.includeComments === true && context.allowComments !== true) ||
    (policy.includeNotes === true && context.allowNotes !== true) ||
    (policy.includeFootnotes === true && context.allowFootnotes !== true) ||
    (policy.includeHeadersFooters === true &&
      context.allowHeadersFooters !== true) ||
    (policy.includeMaster === true && context.allowMaster !== true) ||
    (policy.includeDeleted === true && context.allowDeleted !== true)
  ) {
    return {
      status: "forbidden",
      reason: "Location requires content disallowed by current view policy",
      location,
    };
  }
  return null;
}

export async function computeBytesDigest(bytes: Uint8Array): Promise<string> {
  const subtle = globalThis.crypto?.subtle;
  if (!subtle) {
    throw new Error("Web Crypto subtle.digest is unavailable");
  }
  const copy = new Uint8Array(bytes);
  const digest = await subtle.digest("SHA-256", copy);
  return Array.from(new Uint8Array(digest), (byte) =>
    byte.toString(16).padStart(2, "0"),
  ).join("");
}

type FocusableElement = HTMLElement | SVGElement;

function getFocusedElement(
  container: HTMLElement | ShadowRoot,
  doc: Document,
): FocusableElement | null {
  const root = container.getRootNode();
  const active =
    root instanceof ShadowRoot
      ? (root.activeElement ?? doc.activeElement)
      : doc.activeElement;
  if (!(active instanceof HTMLElement || active instanceof SVGElement)) {
    return null;
  }
  if (active === doc.body || active === doc.documentElement) {
    return null;
  }
  return active;
}

function isInsideModalDialog(target: EventTarget | null): boolean {
  if (!(target instanceof Element)) return false;
  return (
    target.closest(
      'dialog[open], [role="dialog"][aria-modal="true"], [aria-modal="true"]',
    ) !== null
  );
}

/** Non-destructive reveal highlight overlay with accessible status announcement and scoped Escape dismissal. */
export class RevealOverlay {
  private readonly doc: Document;
  private readonly layer: HTMLDivElement;
  private readonly announcer: HTMLDivElement;
  private previousFocus: FocusableElement | null = null;
  private escapeTargets: EventTarget[] = [];
  private active = false;
  private disposed = false;

  private readonly onKeyDown = (event: Event): void => {
    if (!this.active || this.disposed) return;
    if (!(event instanceof KeyboardEvent)) return;
    if (
      event.key !== "Escape" ||
      event.defaultPrevented ||
      event.isComposing ||
      event.keyCode === 229
    ) {
      return;
    }
    const active = getFocusedElement(this.container, this.doc);
    const rawTarget =
      typeof event.composedPath === "function"
        ? (event.composedPath()[0] ?? event.target)
        : event.target;
    if (isInsideModalDialog(rawTarget) || isInsideModalDialog(active)) {
      return;
    }
    if (!this.ownsEventTarget(rawTarget) && !this.ownsEventTarget(active)) {
      return;
    }
    event.preventDefault();
    this.clear(true);
  };

  constructor(private readonly container: HTMLElement | ShadowRoot) {
    this.doc = container.ownerDocument;
    this.layer = this.doc.createElement("div");
    this.layer.dataset.wasmofficeRevealOverlay = "";
    this.layer.setAttribute("aria-hidden", "true");
    Object.assign(this.layer.style, {
      position: "absolute",
      inset: "0",
      pointerEvents: "none",
      overflow: "hidden",
      zIndex: "3",
    });

    this.announcer = this.doc.createElement("div");
    this.announcer.dataset.wasmofficeRevealAnnouncer = "";
    this.announcer.setAttribute("role", "status");
    this.announcer.setAttribute("aria-live", "polite");
    this.announcer.setAttribute("aria-atomic", "true");
    Object.assign(this.announcer.style, {
      position: "absolute",
      width: "1px",
      height: "1px",
      padding: "0",
      margin: "-1px",
      overflow: "hidden",
      clipPath: "inset(50%)",
      whiteSpace: "nowrap",
      border: "0",
      pointerEvents: "none",
    });
  }

  get isActive(): boolean {
    return this.active && !this.disposed;
  }

  show(rects: readonly HighlightRect[], announcement?: string): void {
    if (this.disposed) return;
    if (!this.active) {
      this.previousFocus = getFocusedElement(this.container, this.doc);
    }
    this.active = true;
    this.renderRects(rects);
    if (this.announcer.parentNode !== this.container) {
      this.container.append(this.announcer);
    }
    this.announcer.textContent = announcement ?? "";
    this.detachEscape();
    this.attachEscape();
  }

  updateRects(rects: readonly HighlightRect[]): void {
    if (this.disposed || !this.active) return;
    this.renderRects(rects);
  }

  clear(restoreFocus = false): void {
    this.active = false;
    this.layer.replaceChildren();
    this.layer.remove();
    this.announcer.textContent = "";
    this.detachEscape();

    const target = this.previousFocus;
    this.previousFocus = null;
    if (restoreFocus && target && target.isConnected) {
      const current = getFocusedElement(this.container, this.doc);
      if (
        !isInsideModalDialog(current) &&
        (current === null || this.ownsEventTarget(current))
      ) {
        target.focus({ preventScroll: true });
      }
    }
  }

  dispose(): void {
    if (this.disposed) return;
    this.clear(false);
    this.disposed = true;
    this.announcer.remove();
  }

  private renderRects(rects: readonly HighlightRect[]): void {
    this.layer.replaceChildren();
    for (const rect of rects) {
      if (
        !Number.isFinite(rect.x) ||
        !Number.isFinite(rect.y) ||
        !Number.isFinite(rect.width) ||
        !Number.isFinite(rect.height) ||
        rect.width < 0 ||
        rect.height < 0
      ) {
        continue;
      }
      const box = this.doc.createElement("div");
      box.dataset.wasmofficeRevealBox = "";
      Object.assign(box.style, {
        position: "absolute",
        left: `${rect.x}px`,
        top: `${rect.y}px`,
        width: `${rect.width}px`,
        height: `${rect.height}px`,
        backgroundColor: "rgba(250, 204, 21, 0.35)",
        border: "2px solid #d97706",
        boxSizing: "border-box",
        pointerEvents: "none",
      });
      this.layer.append(box);
    }

    if (this.layer.childElementCount > 0) {
      if (this.layer.parentNode !== this.container) {
        this.container.append(this.layer);
      }
    } else {
      this.layer.remove();
    }
  }

  private ownsEventTarget(target: EventTarget | null): boolean {
    if (!(target instanceof Node)) return false;
    if (this.container.contains(target)) return true;
    const root = this.container.getRootNode();
    return root instanceof ShadowRoot && root.contains(target);
  }

  private attachEscape(): void {
    const root = this.container.getRootNode();
    const target: EventTarget =
      root instanceof ShadowRoot ? root : this.container;
    target.addEventListener("keydown", this.onKeyDown, true);
    this.escapeTargets = [target];
  }

  private detachEscape(): void {
    for (const target of this.escapeTargets) {
      target.removeEventListener("keydown", this.onKeyDown, true);
    }
    this.escapeTargets = [];
  }
}
