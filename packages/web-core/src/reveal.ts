import type {
  DocumentLocation,
  DocumentViewPolicy,
  RevealResult,
} from "@wasmoffice/wasm/inspect";

export interface RevealOptions {
  readonly highlight?: boolean;
  readonly signal?: AbortSignal;
}

export interface RevealValidationContext {
  readonly format: "docx" | "xlsx" | "pptx" | "pdf";
  readonly contentVersion?: string | undefined;
  readonly sessionId?: string | undefined;
  readonly revision: number;
  readonly initialRevision?: number | undefined;
  readonly dirty?: boolean | undefined;
  readonly allowHidden?: boolean | undefined;
  readonly allowComments?: boolean | undefined;
  readonly allowNotes?: boolean | undefined;
  readonly allowDeleted?: boolean | undefined;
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
    const revisionMatchesInitial =
      context.initialRevision === undefined ||
      context.revision === context.initialRevision;
    if (
      !hasMatchingContentVersion ||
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

/** Non-destructive reveal highlight overlay with accessible status announcement and Escape dismissal. */
export class RevealOverlay {
  private readonly doc: Document;
  private readonly layer: HTMLDivElement;
  private readonly announcer: HTMLDivElement;
  private previousFocus: FocusableElement | null = null;
  private escapeTargets: EventTarget[] = [];
  private disposed = false;

  private readonly onKeyDown = (event: Event): void => {
    if (!(event instanceof KeyboardEvent)) return;
    if (event.key !== "Escape" || event.defaultPrevented || event.isComposing) {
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

  show(rects: readonly HighlightRect[], announcement?: string): void {
    if (this.disposed) return;
    this.previousFocus = getFocusedElement(this.container, this.doc);
    this.detachEscape();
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

    if (this.announcer.parentNode !== this.container) {
      this.container.append(this.announcer);
    }
    this.announcer.textContent = announcement ?? "";

    this.attachEscape();
  }

  clear(restoreFocus = false): void {
    this.layer.replaceChildren();
    this.layer.remove();
    this.announcer.textContent = "";
    this.detachEscape();

    const target = this.previousFocus;
    this.previousFocus = null;
    if (restoreFocus && target && target.isConnected) {
      target.focus({ preventScroll: true });
    }
  }

  dispose(): void {
    if (this.disposed) return;
    this.clear(false);
    this.disposed = true;
    this.announcer.remove();
  }

  private attachEscape(): void {
    const targets = new Set<EventTarget>();
    const root = this.container.getRootNode();
    if (root instanceof ShadowRoot || root instanceof Document) {
      targets.add(root);
    } else {
      targets.add(this.container);
    }
    targets.add(this.doc);
    for (const target of targets) {
      target.addEventListener("keydown", this.onKeyDown, true);
    }
    this.escapeTargets = Array.from(targets);
  }

  private detachEscape(): void {
    for (const target of this.escapeTargets) {
      target.removeEventListener("keydown", this.onKeyDown, true);
    }
    this.escapeTargets = [];
  }
}
