import { expectNumber, expectRecord } from "@wasmoffice/wasm";

export type XlsxBatchOpInput =
  | {
      readonly coord: string;
      readonly op: "setNumber";
      readonly value: number;
    }
  | {
      readonly coord: string;
      readonly op: "setString";
      readonly value: string;
    }
  | {
      readonly coord: string;
      readonly op: "setBool";
      readonly value: boolean;
    }
  | {
      readonly coord: string;
      readonly op: "clear";
    }
  | {
      readonly coord: string;
      readonly op: "setFormula";
      readonly formula: string;
    };

export interface CompactionStats {
  readonly stripsBefore: number;
  readonly stripsAfter: number;
  readonly deadCellsRemoved: number;
  readonly reclaimedStrips: number;
  readonly denseToSparseDemotions: number;
}

export function parseCompactionStats(raw: unknown): CompactionStats {
  const obj = expectRecord(raw, "xlsx.compact_storage");
  return {
    stripsBefore: expectNumber(obj, "stripsBefore"),
    stripsAfter: expectNumber(obj, "stripsAfter"),
    deadCellsRemoved: expectNumber(obj, "deadCellsRemoved"),
    reclaimedStrips: expectNumber(obj, "reclaimedStrips"),
    denseToSparseDemotions: expectNumber(obj, "denseToSparseDemotions"),
  };
}
