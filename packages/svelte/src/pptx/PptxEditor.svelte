<script lang="ts">
  import { PptxEditor as ReactPptxEditor } from "@wasmoffice/react/pptx";
  import EditorHost from "../EditorHost.svelte";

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
  component={ReactPptxEditor}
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
