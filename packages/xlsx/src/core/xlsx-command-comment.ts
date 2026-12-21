import { type XlsxQuery } from "./xlsx-query.js";
import type { XlsxRuntime } from "./xlsx-session.js";
export const xlsxCommentCommands = {
  threadsXlsx(
    session: XlsxRuntime,
    {
      revision,
      sheet,
      cell,
    }: { revision: number; sheet: string; cell: string },
  ): XlsxThreads {
    return session.call<XlsxThreads>({
      operation: "threadsXlsx",
      revision,
      sheet,
      cell,
    });
  },
  editThreadXlsx(
    session: XlsxRuntime,
    {
      revision,
      sheet,
      change,
    }: { revision: number; sheet: string; change: XlsxThreadEdit },
  ) {
    checkXlsxThreadEdit(change);
    return session.call<XlsxQuery>({
      operation: "editThreadXlsx",
      revision,
      sheet,
      change,
    });
  },
  getXlsxCell(
    session: XlsxRuntime,
    { sheet, address }: { sheet: string; address: string },
  ): {
    address: string;
    kind: string;
    value: string | number | boolean | null;
    formula: string | null;
    display: string;
  } {
    return session.call({ operation: "getXlsxCell", sheet, address });
  },
  setXlsxCell(
    session: XlsxRuntime,
    {
      revision,
      sheet,
      address,
      value,
      literal,
    }: {
      revision: number;
      sheet: string;
      address: string;
      value: string;
      literal: boolean;
    },
  ): {
    revision: number;
    cell: {
      address: string;
      kind: string;
      value: string | number | boolean | null;
      formula: string | null;
      display: string;
    };
  } {
    return session.call({
      operation: "setXlsxCell",
      revision,
      sheet,
      address,
      value,
      literal,
    });
  },
  setXlsxFormula(
    session: XlsxRuntime,
    {
      revision,
      sheet,
      address,
      formula,
    }: { revision: number; sheet: string; address: string; formula: string },
  ): {
    revision: number;
    cell: {
      address: string;
      kind: string;
      value: string | number | boolean | null;
      formula: string | null;
      display: string;
    };
  } {
    return session.call({
      operation: "setXlsxFormula",
      revision,
      sheet,
      address,
      formula,
    });
  },
  exportXlsxDocumentPdf(
    session: XlsxRuntime,
    {
      revision,
      sheet,
      profile,
      outputBytes,
    }: {
      revision?: number | undefined;
      sheet?: string | undefined;
      profile?: Record<string, string> | undefined;
      outputBytes?: number | undefined;
    },
  ): Uint8Array {
    return session.bytes({
      operation: "exportXlsxDocumentPdf",
      ...(revision === undefined ? {} : { revision }),
      ...(sheet === undefined ? {} : { sheet }),
      ...(profile === undefined ? {} : { profile }),
      ...(outputBytes === undefined ? {} : { outputBytes }),
    });
  },
};
import {
  checkXlsxThreadEdit,
  type XlsxThreads,
  type XlsxThreadEdit,
} from "./xlsx-comments.js";
