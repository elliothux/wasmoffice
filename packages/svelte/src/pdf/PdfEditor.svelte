<script lang="ts">
  import { PdfEditor as ReactPdfEditor } from "@wasmoffice/react/pdf";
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
  component={ReactPdfEditor}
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
