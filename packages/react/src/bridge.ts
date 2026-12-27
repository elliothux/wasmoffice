import {
  createElement,
  useLayoutEffect,
  useRef,
  type ComponentType,
  type RefObject,
} from "react";
import { createRoot, type Root } from "react-dom/client";
import type { EditorFormat } from "@wasmoffice/web-core/editor-state";
import type {
  EditorHost,
  EditorSlotContext,
  EditorSlots,
} from "@wasmoffice/ui/types";

export const EDITOR_SLOT_NAMES = [
  "toolbar",
  "navigation",
  "properties",
  "status",
  "actions",
] as const;

export type EditorSlotName = (typeof EDITOR_SLOT_NAMES)[number];

export interface ReactBridgeHandle<P extends object> {
  render(props: P): void;
  unmount(): void;
}

/**
 * Mounts a single React component into a host DOM element using React 19 `createRoot`.
 * Call `render(nextProps)` on reactive updates to reconcile in place without remounting.
 */
export function createReactBridge<P extends object>(
  container: HTMLElement,
  Component: ComponentType<P>,
): ReactBridgeHandle<P> {
  let root: Root | null = createRoot(container);
  let disposed = false;
  return {
    render(props: P): void {
      if (disposed || !root) return;
      root.render(createElement(Component, props));
    },
    unmount(): void {
      if (disposed || !root) return;
      disposed = true;
      const current = root;
      root = null;
      current.unmount();
    },
  };
}

export type FrameworkSlotRenderer<
  E extends EditorHost = EditorHost,
  F extends EditorFormat = EditorFormat,
> = null | ((context: EditorSlotContext<E, F>) => Node | null | undefined);

export interface FrameworkEditorSlots<
  E extends EditorHost = EditorHost,
  F extends EditorFormat = EditorFormat,
> {
  readonly toolbar?: FrameworkSlotRenderer<E, F> | undefined;
  readonly navigation?: FrameworkSlotRenderer<E, F> | undefined;
  readonly properties?: FrameworkSlotRenderer<E, F> | undefined;
  readonly status?: FrameworkSlotRenderer<E, F> | undefined;
  readonly actions?: FrameworkSlotRenderer<E, F> | undefined;
}

export interface SlotPortalUpdate<
  E extends EditorHost = EditorHost,
  F extends EditorFormat = EditorFormat,
> {
  readonly target: HTMLElement | null;
  readonly context: EditorSlotContext<E, F> | null;
}

export type SlotPortalListener<
  E extends EditorHost = EditorHost,
  F extends EditorFormat = EditorFormat,
> = (update: SlotPortalUpdate<E, F>) => void;

export type SlotPortalListeners<
  E extends EditorHost = EditorHost,
  F extends EditorFormat = EditorFormat,
> = {
  readonly [K in EditorSlotName]?: SlotPortalListener<E, F> | undefined;
};

interface DomSlotHostProps<E extends EditorHost, F extends EditorFormat> {
  readonly renderer: (
    context: EditorSlotContext<E, F>,
  ) => Node | null | undefined;
  readonly context: EditorSlotContext<E, F>;
}

const SLOT_HOST_STYLE = { display: "contents" } as const;

function DomSlotHost<E extends EditorHost, F extends EditorFormat>({
  renderer,
  context,
}: DomSlotHostProps<E, F>) {
  const hostRef = useRef<HTMLDivElement | null>(null);
  useLayoutEffect(() => {
    const el = hostRef.current;
    if (!el) return;
    const node = renderer(context);
    if (!node) {
      if (el.childNodes.length > 0) el.replaceChildren();
      return;
    }
    if (el.childNodes.length !== 1 || el.firstChild !== node) {
      el.replaceChildren(node);
    }
  }, [renderer, context]);
  return createElement("div", { ref: hostRef, style: SLOT_HOST_STYLE });
}

interface PortalSlotHostProps<E extends EditorHost, F extends EditorFormat> {
  readonly onUpdate: SlotPortalListener<E, F>;
  readonly context: EditorSlotContext<E, F>;
}

function PortalSlotHost<E extends EditorHost, F extends EditorFormat>({
  onUpdate,
  context,
}: PortalSlotHostProps<E, F>) {
  const hostRef = useRef<HTMLDivElement | null>(null);
  const listenerRef = useRef(onUpdate);
  const contextRef = useRef(context);
  listenerRef.current = onUpdate;
  contextRef.current = context;

  useLayoutEffect(() => {
    const target = hostRef.current;
    if (!target) return;
    listenerRef.current({ target, context: contextRef.current });
    return () => {
      listenerRef.current({ target: null, context: null });
    };
  }, []);

  useLayoutEffect(() => {
    const target = hostRef.current;
    if (!target) return;
    listenerRef.current({ target, context });
  }, [context]);

  return createElement("div", { ref: hostRef, style: SLOT_HOST_STYLE });
}

/**
 * Adapts framework-native slot renderers and portal targets into React `EditorSlots`.
 * Uses module-level stable host components so React keeps the exact same DOM node
 * across snapshot updates without unmounting or flickering custom slot content.
 */
export function adaptFrameworkSlots<
  E extends EditorHost = EditorHost,
  F extends EditorFormat = EditorFormat,
>(
  slotsRef: { readonly current: FrameworkEditorSlots<E, F> | undefined },
  portalListenersRef?: {
    readonly current: SlotPortalListeners<E, F> | undefined;
  },
): EditorSlots<E, F> | undefined {
  const slots = slotsRef.current;
  const listeners = portalListenersRef?.current;
  let hasAny = false;
  const result: {
    toolbar?: NonNullable<EditorSlots<E, F>["toolbar"]> | null;
    navigation?: NonNullable<EditorSlots<E, F>["navigation"]> | null;
    properties?: NonNullable<EditorSlots<E, F>["properties"]> | null;
    status?: NonNullable<EditorSlots<E, F>["status"]> | null;
    actions?: NonNullable<EditorSlots<E, F>["actions"]> | null;
  } = {};

  for (const name of EDITOR_SLOT_NAMES) {
    const rawSlot = slots?.[name];
    const portalListener = listeners?.[name];
    if (rawSlot === null) {
      hasAny = true;
      result[name] = null;
    } else if (portalListener !== undefined) {
      hasAny = true;
      result[name] = (context: EditorSlotContext<E, F>) => {
        const activeListener =
          portalListenersRef?.current?.[name] ?? portalListener;
        return createElement(PortalSlotHost<E, F>, {
          key: name,
          onUpdate: activeListener,
          context,
        });
      };
    } else if (typeof rawSlot === "function") {
      hasAny = true;
      result[name] = (context: EditorSlotContext<E, F>) => {
        const activeRenderer = slotsRef.current?.[name];
        if (typeof activeRenderer !== "function") return null;
        return createElement(DomSlotHost<E, F>, {
          key: name,
          renderer: activeRenderer,
          context,
        });
      };
    }
  }

  return hasAny ? result : undefined;
}

export type ElementRefInput<T> =
  | T
  | null
  | { readonly current: T | null }
  | { readonly value: T | null }
  | undefined;

/** Normalizes a raw DOM element, React ref object, or Vue ref into a React `RefObject`. */
export function toElementRefObject<T>(
  value: ElementRefInput<T>,
): RefObject<T | null> {
  if (value === null || value === undefined) {
    return { current: null };
  }
  if (typeof value === "object") {
    if ("current" in value) {
      return value;
    }
    if ("value" in value) {
      return {
        get current(): T | null {
          return value.value;
        },
        set current(_next: T | null) {
          /* Read-only projection of an external framework ref. */
        },
      };
    }
  }
  return { current: value };
}
