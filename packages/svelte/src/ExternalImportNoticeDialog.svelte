<script lang="ts">
  import { ExternalImportNoticeDialog as ReactExternalImportNoticeDialog } from "@wasmoffice/react";
  import WidgetHost from "./WidgetHost.svelte";

  let props = $props();
</script>

<WidgetHost component={ReactExternalImportNoticeDialog} widgetProps={props} />
