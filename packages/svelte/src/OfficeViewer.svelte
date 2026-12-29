<script lang="ts">
  import { OfficeViewer as ReactOfficeViewer } from "@wasmoffice/react";
  import EditorHost from "./EditorHost.svelte";

  let {
    viewer = $bindable(null),
    slots,
    class: className,
    style,
    toolbar,
    navigation,
    properties,
    status,
    actions,
    ...rest
  } = $props();
</script>

<EditorHost
  component={ReactOfficeViewer}
  editorProps={rest}
  {slots}
  bind:editor={viewer}
  {className}
  {style}
  {toolbar}
  {navigation}
  {properties}
  {status}
  {actions}
/>
