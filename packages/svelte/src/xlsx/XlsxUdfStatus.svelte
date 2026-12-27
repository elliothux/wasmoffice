<script lang="ts">
  import { XlsxUdfStatus as ReactXlsxUdfStatus } from "@wasmoffice/react/xlsx";
  import WidgetHost from "../WidgetHost.svelte";

  let props = $props();
</script>

<WidgetHost component={ReactXlsxUdfStatus} widgetProps={props} />
