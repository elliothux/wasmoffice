<script lang="ts">
  import { DocxEditor as ReactDocxEditor } from "@wasmoffice/react/docx";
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
  component={ReactDocxEditor}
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
