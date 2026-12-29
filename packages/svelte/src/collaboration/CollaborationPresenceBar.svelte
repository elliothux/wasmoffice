<script lang="ts">
  import { CollaborationPresenceBar as ReactCollaborationPresenceBar } from "@wasmoffice/react/collaboration";
  import WidgetHost from "../WidgetHost.svelte";

  let props = $props();
</script>

<WidgetHost component={ReactCollaborationPresenceBar} widgetProps={props} />
