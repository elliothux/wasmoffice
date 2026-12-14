import type { XlsxQuery } from "./xlsx-query.js";
import type { XlsxRuntime } from "./xlsx-session.js";

export interface XlsxGoalSeekSettings {
  targetCell: string;
  targetValue: number;
  variableCell: string;
}

export interface XlsxGoalSeekResult {
  solution: number;
  reached: number;
  iterations: number;
  query: XlsxQuery;
}

export interface XlsxIterationSettings {
  iterate: boolean;
  maxIterations: number;
  maxChange: number;
}

export interface XlsxExternalWorkbook {
  name: string;
  status: "bound" | "cached" | "missing";
}

export const xlsxWhatIfCommands = {
  goalSeekXlsx(
    session: XlsxRuntime,
    command: XlsxGoalSeekSettings & { revision: number; sheet: string },
  ): XlsxGoalSeekResult {
    return session.call({ operation: "goalSeekXlsx", ...command });
  },
  setIterationXlsx(
    session: XlsxRuntime,
    command: XlsxIterationSettings & { revision: number },
  ): XlsxQuery {
    return session.call({ operation: "setIterationXlsx", ...command });
  },
  bindExternalWorkbookXlsx(
    session: XlsxRuntime,
    command: { revision: number; name: string; bytes: Uint8Array | null },
  ): XlsxQuery {
    return session.call({ operation: "bindExternalWorkbookXlsx", ...command });
  },
};
