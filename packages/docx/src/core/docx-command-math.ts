import { type EditState } from "./docx-format.js";

import {
  type DocxMathEdit,
  type DocxFractionEdit,
  type DocxScriptEdit,
  checkDocxFractionEdit,
  checkDocxScriptEdit,
  checkDocxMathEdit,
  type DocxMathFractions,
  type DocxMathScripts,
  type DocxMathExpressions,
} from "./docx-math.js";
import type { DocxRuntime } from "./docx-session.js";
export const docxMathCommands = {
  mathExpressions(session: DocxRuntime, { revision }: { revision: number }) {
    return session.call<DocxMathExpressions>({
      operation: "docxMathExpressions",
      revision,
    });
  },
  editMath(
    session: DocxRuntime,
    {
      revision,
      math,
    }: {
      revision: number;
      math: DocxMathEdit;
    },
  ): EditState {
    checkDocxMathEdit(math);
    return session.call<EditState>({
      operation: "editDocxMath",
      revision,
      math,
    });
  },
  mathFractions(session: DocxRuntime, { revision }: { revision: number }) {
    return session.call<DocxMathFractions>({
      operation: "docxMathFractions",
      revision,
    });
  },
  mathScripts(session: DocxRuntime, { revision }: { revision: number }) {
    return session.call<DocxMathScripts>({
      operation: "docxMathScripts",
      revision,
    });
  },
  editMathFraction(
    session: DocxRuntime,
    {
      revision,
      fraction,
    }: {
      revision: number;
      fraction: DocxFractionEdit;
    },
  ): EditState {
    checkDocxFractionEdit(fraction);
    return session.call<EditState>({
      operation: "editDocxMathFraction",
      revision,
      fraction,
    });
  },
  editMathScript(
    session: DocxRuntime,
    {
      revision,
      script,
    }: {
      revision: number;
      script: DocxScriptEdit;
    },
  ): EditState {
    checkDocxScriptEdit(script);
    return session.call<EditState>({
      operation: "editDocxMathScript",
      revision,
      script,
    });
  },
};
