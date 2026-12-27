<script lang="ts">
  import type { ComponentType } from "react";
  import {
    createReactBridge,
    type ReactBridgeHandle,
  } from "@wasmoffice/react/bridge";

  interface Props {
    component: ComponentType<Record<string, unknown>>;
    widgetProps: Record<string, unknown>;
  }

  let { component, widgetProps }: Props = $props();

  let hostEl = $state<HTMLDivElement | null>(null);
  let bridge = $state.raw<ReactBridgeHandle<Record<string, unknown>> | null>(
    null,
  );

  $effect(() => {
    const el = hostEl;
    if (!el) return;
    const handle = createReactBridge(el, component);
    bridge = handle;
    return () => {
      handle.unmount();
      bridge = null;
    };
  });

  $effect(() => {
    const activeBridge = bridge;
    if (!activeBridge) return;
    const next: Record<string, unknown> = {};
    for (const [key, value] of Object.entries(widgetProps)) {
      if (value !== undefined) next[key] = value;
    }
    activeBridge.render(next);
  });
</script>

<div bind:this={hostEl} class="wasmoffice-svelte-widget"></div>
