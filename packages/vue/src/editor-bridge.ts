import {
  Teleport,
  defineComponent,
  h,
  onBeforeUnmount,
  onMounted,
  shallowReactive,
  shallowRef,
  watchEffect,
  type DefineSetupFnComponent,
  type SlotsType,
  type VNodeChild,
} from "vue";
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
  type SlotPortalUpdate,
} from "@wasmoffice/react/bridge";

export type VueEditorSlots<
  E extends EditorHost = EditorHost,
  F extends EditorFormat = EditorFormat,
> = Partial<{
  toolbar: (context: EditorSlotContext<E, F>) => VNodeChild;
  navigation: (context: EditorSlotContext<E, F>) => VNodeChild;
  properties: (context: EditorSlotContext<E, F>) => VNodeChild;
  status: (context: EditorSlotContext<E, F>) => VNodeChild;
  actions: (context: EditorSlotContext<E, F>) => VNodeChild;
}>;

export interface VueEditorExposed<Instance> {
  getInstance(): Instance | null;
}

export type VueEditorComponent<
  PublicProps extends object,
  E extends EditorHost = EditorHost,
  F extends EditorFormat = EditorFormat,
> = DefineSetupFnComponent<
  PublicProps,
  Record<never, never>,
  SlotsType<VueEditorSlots<E, F>>
>;

export type VueWidgetComponent<Props extends object> =
  DefineSetupFnComponent<Props>;

const EDITOR_PROP_NAMES = [
  "document",
  "collaboration",
  "resources",
  "recovery",
  "theme",
  "locale",
  "mode",
  "allowDropOpen",
  "commands",
  "plugins",
  "onPluginError",
  "revealPolicy",
  "onSave",
  "onOpen",
  "signal",
  "styleNonce",
  "commentAuthor",
  "budget",
  "fileBudget",
  "providers",
  "previewOnly",
  "onReady",
  "onChange",
  "onError",
  "onImport",
  "onCreateEditableCopy",
  "showImportNotice",
] as const;

const HOST_STYLE = {
  position: "relative",
  height: "100%",
  minHeight: "0",
} as const;

export function createVueEditorComponent<
  PublicProps extends object,
  ReactProps extends object,
  Instance,
  E extends EditorHost = EditorHost,
  F extends EditorFormat = EditorFormat,
>(
  displayName: string,
  ReactComponent: ComponentType<ReactProps>,
): VueEditorComponent<PublicProps, E, F> {
  return defineComponent<
    PublicProps,
    Record<never, never>,
    string,
    SlotsType<VueEditorSlots<E, F>>
  >(
    (rawProps, { slots: vueSlots, attrs, expose }) => {
      const hostEl = shallowRef<HTMLDivElement | null>(null);
      const instanceRef = shallowRef<Instance | null>(null);
      const portalStates = shallowReactive<
        Partial<Record<EditorSlotName, SlotPortalUpdate<E, F>>>
      >({});
      let bridge: ReactBridgeHandle<Record<string, unknown>> | null = null;

      const slotsRef: { current: FrameworkEditorSlots<E, F> | undefined } = {
        current: undefined,
      };
      const portalListenersRef: { current: SlotPortalListeners<E, F> } = {
        current: {},
      };

      const buildPortalListeners = (): SlotPortalListeners<E, F> => {
        const listeners: {
          [K in EditorSlotName]?: (update: SlotPortalUpdate<E, F>) => void;
        } = {};
        for (const name of EDITOR_SLOT_NAMES) {
          if (vueSlots[name] !== undefined) {
            listeners[name] = (update) => {
              portalStates[name] = update;
            };
          }
        }
        return listeners;
      };

      const syncRef = (instance: Instance | null): void => {
        instanceRef.value = instance;
      };

      const readForwardedProps = (): Record<string, unknown> => {
        const propRecord = rawProps as Record<string, unknown>;
        const next: Record<string, unknown> = {};
        for (const name of EDITOR_PROP_NAMES) {
          const val = propRecord[name];
          if (val !== undefined) next[name] = val;
        }
        const rawSlots = propRecord["slots"];
        slotsRef.current =
          rawSlots !== undefined
            ? (rawSlots as FrameworkEditorSlots<E, F>)
            : undefined;
        portalListenersRef.current = buildPortalListeners();
        const adaptedSlots = adaptFrameworkSlots(slotsRef, portalListenersRef);
        if (adaptedSlots !== undefined) next["slots"] = adaptedSlots;
        next["ref"] = syncRef;
        return next;
      };

      const exposed: VueEditorExposed<Instance> = {
        getInstance: () => instanceRef.value,
      };
      expose(exposed);

      onMounted(() => {
        const el = hostEl.value;
        if (!el) return;
        bridge = createReactBridge(
          el,
          ReactComponent as ComponentType<Record<string, unknown>>,
        );
        bridge.render(readForwardedProps());
      });

      watchEffect(() => {
        const forwarded = readForwardedProps();
        bridge?.render(forwarded);
      });

      onBeforeUnmount(() => {
        bridge?.unmount();
        bridge = null;
        instanceRef.value = null;
        for (const name of EDITOR_SLOT_NAMES) {
          delete portalStates[name];
        }
      });

      return () => {
        const children = [
          h("div", {
            ...attrs,
            ref: hostEl,
            class: ["wasmoffice-vue-host", attrs["class"]],
            style: [HOST_STYLE, attrs["style"]],
          }),
        ];
        for (const name of EDITOR_SLOT_NAMES) {
          const slotFn = vueSlots[name];
          const state = portalStates[name];
          if (slotFn && state?.target && state.context) {
            children.push(
              h(Teleport, { to: state.target, key: name }, [
                slotFn(state.context) ?? null,
              ]),
            );
          }
        }
        return children;
      };
    },
    {
      name: displayName,
      inheritAttrs: false,
      props: [...EDITOR_PROP_NAMES, "slots"] as (keyof PublicProps)[],
    },
  );
}

export function createVueWidgetComponent<Props extends object>(
  displayName: string,
  ReactComponent: ComponentType<Props>,
  propNames: readonly (keyof Props & string)[],
): VueWidgetComponent<Props> {
  return defineComponent<Props>(
    (rawProps) => {
      const hostEl = shallowRef<HTMLDivElement | null>(null);
      let bridge: ReactBridgeHandle<Record<string, unknown>> | null = null;

      const readProps = (): Record<string, unknown> => {
        const propRecord = rawProps as Record<string, unknown>;
        const next: Record<string, unknown> = {};
        for (const name of propNames) {
          const val = propRecord[name];
          if (val !== undefined) next[name] = val;
        }
        return next;
      };

      onMounted(() => {
        const el = hostEl.value;
        if (!el) return;
        bridge = createReactBridge(
          el,
          ReactComponent as ComponentType<Record<string, unknown>>,
        );
        bridge.render(readProps());
      });

      watchEffect(() => {
        const forwarded = readProps();
        bridge?.render(forwarded);
      });

      onBeforeUnmount(() => {
        bridge?.unmount();
        bridge = null;
      });

      return () => h("div", { ref: hostEl, class: "wasmoffice-vue-widget" });
    },
    {
      name: displayName,
      props: [...propNames],
    },
  );
}
