import {
  createEffect,
  createRoot,
  createSignal,
  onCleanup,
  onMount,
  type Component,
  type JSX,
  type Setter,
} from "solid-js";
import { insert } from "solid-js/web";
import type { ComponentType } from "react";
import type { EditorFormat } from "@wasmoffice/web-core/editor-state";
import type { EditorHost, EditorSlotContext } from "@wasmoffice/ui/types";
import {
  EDITOR_SLOT_NAMES,
  adaptFrameworkSlots,
  createReactBridge,
  type EditorSlotName,
  type FrameworkEditorSlots,
  type ReactBridgeHandle,
  type SlotPortalListeners,
} from "@wasmoffice/react/bridge";

export type SolidSlotRenderer<
  E extends EditorHost = EditorHost,
  F extends EditorFormat = EditorFormat,
> = null | ((context: EditorSlotContext<E, F>) => JSX.Element);

export interface SolidEditorSlots<
  E extends EditorHost = EditorHost,
  F extends EditorFormat = EditorFormat,
> {
  readonly toolbar?: SolidSlotRenderer<E, F> | undefined;
  readonly navigation?: SolidSlotRenderer<E, F> | undefined;
  readonly properties?: SolidSlotRenderer<E, F> | undefined;
  readonly status?: SolidSlotRenderer<E, F> | undefined;
  readonly actions?: SolidSlotRenderer<E, F> | undefined;
}

export interface SolidHostStyleProps {
  readonly class?: string | undefined;
  readonly style?: string | JSX.CSSProperties | undefined;
}

interface MountedSlotEntry<E extends EditorHost, F extends EditorFormat> {
  readonly target: HTMLElement;
  readonly setContext: Setter<EditorSlotContext<E, F>>;
  readonly dispose: () => void;
}

interface SolidEditorPropShape extends SolidHostStyleProps {
  readonly slots?: unknown;
  readonly ref?: ((instance: unknown) => void) | undefined;
}

function readAllProps<Props extends object>(
  props: Props,
  exclude?: ReadonlySet<string>,
): Record<string, unknown> {
  const next: Record<string, unknown> = {};
  for (const key of Object.keys(props)) {
    if (exclude?.has(key)) continue;
    const value = (props as Record<string, unknown>)[key];
    if (value !== undefined) next[key] = value;
  }
  return next;
}

function applyHostPresentation(
  host: HTMLDivElement,
  className: string | undefined,
  style: string | JSX.CSSProperties | undefined,
): void {
  host.className = className
    ? `wasmoffice-solid-host ${className}`
    : "wasmoffice-solid-host";
  host.style.cssText = "position: relative; height: 100%; min-height: 0;";
  if (typeof style === "string") {
    host.style.cssText += ` ${style}`;
  } else if (style) {
    for (const [key, value] of Object.entries(style)) {
      if (value !== undefined) {
        const prop = key.startsWith("--")
          ? key
          : key.replace(/[A-Z]/g, (ch) => `-${ch.toLowerCase()}`);
        host.style.setProperty(prop, String(value));
      }
    }
  }
}

const EXCLUDED_EDITOR_KEYS = new Set(["ref", "slots", "class", "style"]);

export function createSolidEditorComponent<
  PublicProps extends object,
  ReactProps extends object,
  Instance,
  E extends EditorHost = EditorHost,
  F extends EditorFormat = EditorFormat,
>(ReactComponent: ComponentType<ReactProps>): Component<PublicProps> {
  return (props: PublicProps): JSX.Element => {
    if (typeof document === "undefined") {
      return null;
    }

    const host = document.createElement("div");
    applyHostPresentation(
      host,
      (props as SolidEditorPropShape).class,
      (props as SolidEditorPropShape).style,
    );

    let bridge: ReactBridgeHandle<Record<string, unknown>> | null = null;
    let activeInstance: Instance | null = null;

    const mountedSlots = new Map<EditorSlotName, MountedSlotEntry<E, F>>();
    const slotsRef: { current: FrameworkEditorSlots<E, F> | undefined } = {
      current: undefined,
    };
    const portalListenersRef: { current: SlotPortalListeners<E, F> } = {
      current: {},
    };

    const disposeSlot = (name: EditorSlotName): void => {
      const existing = mountedSlots.get(name);
      if (!existing) return;
      mountedSlots.delete(name);
      existing.dispose();
      existing.target.replaceChildren();
    };

    const disposeAllSlots = (): void => {
      for (const name of mountedSlots.keys()) {
        disposeSlot(name);
      }
    };

    const syncRef = (instance: Instance | null): void => {
      activeInstance = instance;
      const userRef = (props as SolidEditorPropShape).ref as
        ((instance: Instance | null) => void) | undefined;
      userRef?.(instance);
    };

    const buildForwarded = (): Record<string, unknown> => {
      applyHostPresentation(
        host,
        (props as SolidEditorPropShape).class,
        (props as SolidEditorPropShape).style,
      );
      const next = readAllProps(props, EXCLUDED_EDITOR_KEYS);
      const rawSlots = (props as SolidEditorPropShape).slots as
        SolidEditorSlots<E, F> | undefined;
      const suppressed: {
        toolbar?: null;
        navigation?: null;
        properties?: null;
        status?: null;
        actions?: null;
      } = {};
      const listeners: {
        [K in EditorSlotName]?: SlotPortalListeners<E, F>[K];
      } = {};

      for (const name of EDITOR_SLOT_NAMES) {
        const slot = rawSlots?.[name];
        if (slot === null) {
          disposeSlot(name);
          suppressed[name] = null;
        } else if (typeof slot === "function") {
          listeners[name] = ({ target, context }) => {
            if (!target || !context) {
              disposeSlot(name);
              return;
            }
            const existing = mountedSlots.get(name);
            if (existing && existing.target === target) {
              existing.setContext(() => context);
              return;
            }
            disposeSlot(name);
            const [contextSignal, setContext] =
              createSignal<EditorSlotContext<E, F>>(context);
            createRoot((dispose) => {
              insert(target, () => {
                const currentSlots = (props as SolidEditorPropShape).slots as
                  SolidEditorSlots<E, F> | undefined;
                const activeRenderer = currentSlots?.[name];
                return typeof activeRenderer === "function"
                  ? activeRenderer(contextSignal())
                  : null;
              });
              mountedSlots.set(name, { target, setContext, dispose });
            });
          };
        } else {
          disposeSlot(name);
        }
      }

      slotsRef.current = suppressed;
      portalListenersRef.current = listeners;
      const adapted = adaptFrameworkSlots(slotsRef, portalListenersRef);
      if (adapted !== undefined) next["slots"] = adapted;
      next["ref"] = syncRef;
      return next;
    };

    onMount(() => {
      bridge = createReactBridge(
        host,
        ReactComponent as ComponentType<Record<string, unknown>>,
      );
      bridge.render(buildForwarded());
    });

    createEffect(() => {
      const forwarded = buildForwarded();
      bridge?.render(forwarded);
    });

    onCleanup(() => {
      disposeAllSlots();
      bridge?.unmount();
      bridge = null;
      if (activeInstance !== null) {
        const userRef = (props as SolidEditorPropShape).ref as
          ((instance: Instance | null) => void) | undefined;
        userRef?.(null);
        activeInstance = null;
      }
    });

    return host;
  };
}

export function createSolidWidgetComponent<Props extends object>(
  ReactComponent: ComponentType<Props>,
  transform?: (props: Props) => Record<string, unknown>,
): Component<Props> {
  return (props: Props): JSX.Element => {
    if (typeof document === "undefined") {
      return null;
    }

    const host = document.createElement("div");
    host.className = "wasmoffice-solid-widget";
    let bridge: ReactBridgeHandle<Record<string, unknown>> | null = null;

    const readProps = (): Record<string, unknown> =>
      transform ? transform(props) : readAllProps(props);

    onMount(() => {
      bridge = createReactBridge(
        host,
        ReactComponent as ComponentType<Record<string, unknown>>,
      );
      bridge.render(readProps());
    });

    createEffect(() => {
      const forwarded = readProps();
      bridge?.render(forwarded);
    });

    onCleanup(() => {
      bridge?.unmount();
      bridge = null;
    });

    return host;
  };
}
