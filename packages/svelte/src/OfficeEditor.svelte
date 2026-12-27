<script lang="ts">
  import { OfficeEditor as ReactOfficeEditor } from "@wasmoffice/react";
  import EditorHost from "./EditorHost.svelte";

  let {
    editor = $bindable(null),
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
  component={ReactOfficeEditor}
  editorProps={rest}
  {slots}
  bind:editor
  {className}
  {style}
  {toolbar}
  {navigation}
  {properties}
  {status}
  {actions}
/>
