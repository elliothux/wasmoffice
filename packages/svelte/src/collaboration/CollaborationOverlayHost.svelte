<script lang="ts">
  import { CollaborationOverlayHost as ReactCollaborationOverlayHost } from "@wasmoffice/react/collaboration";
  import { toElementRefObject } from "@wasmoffice/react/bridge";
  import WidgetHost from "../WidgetHost.svelte";

  let { sourceRef, scrollContainerRef, ...rest } = $props();

  const forwarded = $derived({
    ...rest,
    sourceRef: toElementRefObject(sourceRef),
    ...(scrollContainerRef !== undefined
      ? { scrollContainerRef: toElementRefObject(scrollContainerRef) }
      : {}),
  });
</script>

<WidgetHost
  component={ReactCollaborationOverlayHost}
  widgetProps={forwarded}
/>
