<script lang="ts">
  import type { Snippet } from "svelte";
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

  interface Props {
    component: ComponentType<Record<string, unknown>>;
    editorProps: Record<string, unknown>;
    slots?: FrameworkEditorSlots<EditorHost, EditorFormat> | undefined;
    editor?: unknown;
    className?: string | undefined;
    style?: string | undefined;
    toolbar?: Snippet<[EditorSlotContext<EditorHost, EditorFormat>]> | undefined;
    navigation?: Snippet<[EditorSlotContext<EditorHost, EditorFormat>]> | undefined;
    properties?: Snippet<[EditorSlotContext<EditorHost, EditorFormat>]> | undefined;
    status?: Snippet<[EditorSlotContext<EditorHost, EditorFormat>]> | undefined;
    actions?: Snippet<[EditorSlotContext<EditorHost, EditorFormat>]> | undefined;
  }

  let {
    component,
    editorProps,
    slots,
    editor = $bindable(null),
    className,
    style,
    toolbar,
    navigation,
    properties,
    status,
    actions,
  }: Props = $props();

  let hostEl = $state<HTMLDivElement | null>(null);
  let bridge = $state.raw<ReactBridgeHandle<Record<string, unknown>> | null>(
    null,
  );
  let portalTargets = $state.raw<
    Partial<Record<EditorSlotName, SlotPortalUpdate<EditorHost, EditorFormat>>>
  >({});

  const slotsRef: {
    current: FrameworkEditorSlots<EditorHost, EditorFormat> | undefined;
  } = { current: undefined };
  const portalListenersRef: {
    current: SlotPortalListeners<EditorHost, EditorFormat>;
  } = { current: {} };

  const syncRef = (instance: unknown): void => {
    editor = instance;
  };

  function updatePortal(
    name: EditorSlotName,
    update: SlotPortalUpdate<EditorHost, EditorFormat>,
  ): void {
    portalTargets = { ...portalTargets, [name]: update };
  }

  function portalTo(target: HTMLElement): (node: HTMLElement) => () => void {
    return (node) => {
      if (node.parentNode !== target) {
        target.appendChild(node);
      }
      return () => {
        node.remove();
      };
    };
  }

  function getSnippet(
    name: EditorSlotName,
  ): Snippet<[EditorSlotContext<EditorHost, EditorFormat>]> | undefined {
    switch (name) {
      case "toolbar":
        return toolbar;
      case "navigation":
        return navigation;
      case "properties":
        return properties;
      case "status":
        return status;
      case "actions":
        return actions;
    }
  }

  $effect(() => {
    const el = hostEl;
    if (!el) return;
    const handle = createReactBridge(el, component);
    bridge = handle;
    return () => {
      handle.unmount();
      bridge = null;
      portalTargets = {};
      editor = null;
    };
  });

  $effect(() => {
    const activeBridge = bridge;
    if (!activeBridge) return;
    const next: Record<string, unknown> = {};
    for (const [key, value] of Object.entries(editorProps)) {
      if (value !== undefined) next[key] = value;
    }
    slotsRef.current = slots;
    const listeners: {
      [K in EditorSlotName]?: (
        update: SlotPortalUpdate<EditorHost, EditorFormat>,
      ) => void;
    } = {};
    for (const name of EDITOR_SLOT_NAMES) {
      if (getSnippet(name) !== undefined) {
        listeners[name] = (update) => updatePortal(name, update);
      }
    }
    portalListenersRef.current = listeners;
    const adaptedSlots = adaptFrameworkSlots(slotsRef, portalListenersRef);
    if (adaptedSlots !== undefined) next["slots"] = adaptedSlots;
    next["ref"] = syncRef;
    activeBridge.render(next);
  });

  const activePortals = $derived(
    EDITOR_SLOT_NAMES.flatMap((name) => {
      const snippet = getSnippet(name);
      const portal = portalTargets[name];
      if (!snippet || !portal?.target || !portal.context) return [];
      return [
        { name, snippet, target: portal.target, context: portal.context },
      ];
    }),
  );
</script>

<div
  bind:this={hostEl}
  class={className ? `wasmoffice-svelte-host ${className}` : "wasmoffice-svelte-host"}
  style={style
    ? `position: relative; height: 100%; min-height: 0; ${style}`
    : "position: relative; height: 100%; min-height: 0;"}
></div>

{#each activePortals as entry (entry.name)}
  <div style="display: contents;" {@attach portalTo(entry.target)}>
    {@render entry.snippet(entry.context)}
  </div>
{/each}
