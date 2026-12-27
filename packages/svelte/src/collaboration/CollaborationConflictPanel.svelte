<script lang="ts">
  import { CollaborationConflictPanel as ReactCollaborationConflictPanel } from "@wasmoffice/react/collaboration";
  import WidgetHost from "../WidgetHost.svelte";

  let props = $props();
</script>

<WidgetHost component={ReactCollaborationConflictPanel} widgetProps={props} />
