<script lang="ts">
  import { CollaborationStatusBar as ReactCollaborationStatusBar } from "@wasmoffice/react/collaboration";
  import WidgetHost from "../WidgetHost.svelte";

  let props = $props();
</script>

<WidgetHost component={ReactCollaborationStatusBar} widgetProps={props} />
