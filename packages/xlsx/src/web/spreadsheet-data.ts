import { spreadsheetDate } from "../core/xlsx-filter.js";
import type { SpreadsheetHost } from "./spreadsheet-host.js";
import type { XlsxClient } from "./xlsx.js";
import type {
  XlsxSubtotalSettings,
  XlsxDuplicateSettings,
  XlsxTextColumnSettings,
  XlsxConsolidateSettings,
  XlsxGoalSeekResult,
  XlsxGoalSeekSettings,
  XlsxIterationSettings,
} from "../core/xlsx.js";

export function createSpreadsheetData(
  client: XlsxClient,
  host: SpreadsheetHost,
) {
  return {
    numberFormatSamples(formats: readonly string[]) {
      return host.read(
        () => client.execute({ operation: "numberFormatSamplesXlsx", formats }),
        false,
      );
    },
    recalculate(): Promise<void> {
      return host.change(() =>
        client.execute({
          operation: "recalculateXlsx",
          date: spreadsheetDate(),
          revision: host.state().revision,
        }),
      );
    },
    async goalSeek(
      settings: XlsxGoalSeekSettings,
      signal?: AbortSignal,
    ): Promise<XlsxGoalSeekResult> {
      let result: XlsxGoalSeekResult | undefined;
      await host.change(async () => {
        const { revision, sheet } = host.state();
        result = await client.execute(
          { operation: "goalSeekXlsx", revision, sheet, ...settings },
          signal ? { signal } : undefined,
        );
        return result.query;
      }, false);
      if (!result) throw new Error("Goal Seek did not run");
      return result;
    },
    setIteration(settings: XlsxIterationSettings): Promise<void> {
      return host.change(
        () =>
          client.execute({
            operation: "setIterationXlsx",
            revision: host.state().revision,
            ...settings,
          }),
        false,
      );
    },
    bindExternalWorkbook(
      name: string,
      bytes: Uint8Array | null,
    ): Promise<void> {
      return host.change(() =>
        client.execute({
          operation: "bindExternalWorkbookXlsx",
          revision: host.state().revision,
          name,
          bytes,
        }),
      );
    },
    subtotals(settings: XlsxSubtotalSettings) {
      return host.read(() =>
        client.execute({
          operation: "subtotalsXlsx",
          revision: host.state().revision,
          sheet: host.state().sheet,
          settings: settings,
        }),
      );
    },
    duplicates(settings: XlsxDuplicateSettings) {
      return host.read(() =>
        client.execute({
          operation: "duplicatesXlsx",
          revision: host.state().revision,
          sheet: host.state().sheet,
          settings: settings,
        }),
      );
    },
    textColumns(settings: XlsxTextColumnSettings) {
      return host.read(() =>
        client.execute({
          operation: "textColumnsXlsx",
          revision: host.state().revision,
          sheet: host.state().sheet,
          settings: settings,
        }),
      );
    },
    consolidation(settings: XlsxConsolidateSettings) {
      return host.read(() =>
        client.execute({
          operation: "consolidationXlsx",
          revision: host.state().revision,
          sheet: host.state().sheet,
          settings: settings,
        }),
      );
    },
  };
}
