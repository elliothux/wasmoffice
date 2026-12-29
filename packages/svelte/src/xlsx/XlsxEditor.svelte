<script lang="ts">
  import { XlsxEditor as ReactXlsxEditor } from "@wasmoffice/react/xlsx";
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
  component={ReactXlsxEditor}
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
