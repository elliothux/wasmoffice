import {
  SURFACE_CSS_CLASSES,
  type SurfaceA11ySnapshot,
  type SurfaceFormat,
} from "./surface-types.js";

interface SavedAttribute {
  readonly name: string;
  readonly value: string | null;
}

const TRACKED_CONTAINER_ATTRS = [
  "role",
  "aria-label",
  "aria-readonly",
  "data-wasmoffice-instance",
  "data-wasmoffice-format",
] as const;

export interface SurfaceA11yOptions {
  readonly container: HTMLElement;
  readonly instanceId: string;
  readonly format: SurfaceFormat;
  readonly label: string;
  readonly readOnly: boolean;
}

/**
 * Instance-scoped ARIA bridge keeping container attributes, input-sink roles,
 * and a polite live region isolated per {@link WasmOfficeSurface} instance.
 */
export class SurfaceA11yBridge {
  private readonly container: HTMLElement;
  private readonly instanceId: string;
  private readonly savedContainerAttrs: readonly SavedAttribute[];
  private readonly liveNode: HTMLDivElement;

  private label: string;
  private readOnly: boolean;
  private focused = false;
  private activeTargetId: string | null = null;
  private liveAnnouncement = "";
  private sink: HTMLTextAreaElement | null = null;
  private disposed = false;

  constructor(options: SurfaceA11yOptions) {
    this.container = options.container;
    this.instanceId = options.instanceId;
    this.label = options.label;
    this.readOnly = options.readOnly;
    this.savedContainerAttrs = TRACKED_CONTAINER_ATTRS.map((name) => ({
      name,
      value: options.container.getAttribute(name),
    }));

    this.container.setAttribute("data-wasmoffice-instance", options.instanceId);
    this.container.setAttribute("data-wasmoffice-format", options.format);
    this.syncContainerAttributes();

    const doc = options.container.ownerDocument;
    const liveNode = doc.createElement("div");
    liveNode.setAttribute("role", "status");
    liveNode.setAttribute("aria-live", "polite");
    liveNode.setAttribute("aria-atomic", "true");
    liveNode.setAttribute("data-wasmoffice-live", options.instanceId);
    liveNode.classList.add(SURFACE_CSS_CLASSES.visuallyHidden);
    this.container.appendChild(liveNode);
    this.liveNode = liveNode;
  }

  private get containerRole(): "application" | "region" {
    return this.readOnly ? "region" : "application";
  }

  private syncContainerAttributes(): void {
    this.container.setAttribute("role", this.containerRole);
    this.container.setAttribute("aria-label", this.label);
    this.container.setAttribute(
      "aria-readonly",
      this.readOnly ? "true" : "false",
    );
  }

  private syncSinkAttributes(): void {
    const sink = this.sink;
    if (sink === null) {
      return;
    }
    sink.setAttribute("role", this.readOnly ? "document" : "textbox");
    sink.setAttribute("aria-label", this.label);
    sink.setAttribute("aria-readonly", this.readOnly ? "true" : "false");
    sink.setAttribute("aria-multiline", "true");
    sink.setAttribute("aria-autocomplete", "none");
    sink.setAttribute("aria-live", "off");
    sink.setAttribute("tabindex", "0");
    sink.setAttribute("data-wasmoffice-sink", this.instanceId);
    sink.readOnly = this.readOnly;
  }

  attachSink(sink: HTMLTextAreaElement): void {
    if (this.disposed) {
      return;
    }
    this.sink = sink;
    this.syncSinkAttributes();
  }

  setFocused(focused: boolean): void {
    if (this.disposed) {
      return;
    }
    this.focused = focused;
  }

  setActiveTarget(targetId: string | null): void {
    if (this.disposed) {
      return;
    }
    this.activeTargetId = targetId;
  }

  setLabel(label: string): void {
    if (this.disposed) {
      return;
    }
    this.label = label;
    this.syncContainerAttributes();
    this.syncSinkAttributes();
  }

  setReadOnly(readOnly: boolean): void {
    if (this.disposed) {
      return;
    }
    this.readOnly = readOnly;
    this.syncContainerAttributes();
    this.syncSinkAttributes();
  }

  announce(message: string): void {
    if (this.disposed) {
      return;
    }
    this.liveAnnouncement = message;
    this.liveNode.textContent = message;
  }

  getA11ySnapshot(): SurfaceA11ySnapshot {
    return {
      role: this.containerRole,
      label: this.label,
      readOnly: this.readOnly,
      focused: this.focused,
      activeTargetId: this.activeTargetId,
      liveAnnouncement: this.liveAnnouncement,
    };
  }

  dispose(): void {
    if (this.disposed) {
      return;
    }
    this.disposed = true;
    this.focused = false;
    this.sink = null;
    this.liveNode.textContent = "";
    this.liveNode.remove();
    for (const saved of this.savedContainerAttrs) {
      if (saved.value === null) {
        this.container.removeAttribute(saved.name);
      } else {
        this.container.setAttribute(saved.name, saved.value);
      }
    }
  }
}
