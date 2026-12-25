import type {
  ProtocolCustomObjectDeleteResult,
  ProtocolCustomObjectListResult,
  ProtocolCustomObjectMutationResult,
  ProtocolDeleteCustomObjectRequest,
  ProtocolDuplicateCustomObjectRequest,
  ProtocolListCustomObjectsRequest,
  ProtocolUpsertCustomObjectRequest,
} from "@wasmoffice/wasm/protocol-manifest";
import type {
  ProtocolCancelXlsxUdfCalculationRequest,
  ProtocolListXlsxFunctionsRequest,
  ProtocolRegisterXlsxFunctionsRequest,
  ProtocolResumeXlsxUdfCalculationRequest,
  ProtocolSetXlsxUdfCachePolicyRequest,
  ProtocolUnregisterXlsxFunctionsRequest,
  ProtocolXlsxUdfCachePolicyInfo,
  ProtocolXlsxUdfCalculationResult,
  ProtocolXlsxUdfCancelResult,
  ProtocolXlsxUdfFunctionListResult,
} from "./protocol.generated.js";
import type { XlsxRuntime } from "./xlsx-session.js";

export const xlsxP43Commands = {
  registerXlsxFunctions(
    session: XlsxRuntime,
    command: ProtocolRegisterXlsxFunctionsRequest,
  ): ProtocolXlsxUdfFunctionListResult {
    return session.call<ProtocolXlsxUdfFunctionListResult>({
      ...command,
      operation: "registerXlsxFunctions",
    });
  },
  unregisterXlsxFunctions(
    session: XlsxRuntime,
    command: ProtocolUnregisterXlsxFunctionsRequest,
  ): ProtocolXlsxUdfFunctionListResult {
    return session.call<ProtocolXlsxUdfFunctionListResult>({
      ...command,
      operation: "unregisterXlsxFunctions",
    });
  },
  listXlsxFunctions(
    session: XlsxRuntime,
    command: ProtocolListXlsxFunctionsRequest,
  ): ProtocolXlsxUdfFunctionListResult {
    return session.call<ProtocolXlsxUdfFunctionListResult>({
      ...command,
      operation: "listXlsxFunctions",
    });
  },
  setXlsxUdfCachePolicy(
    session: XlsxRuntime,
    command: ProtocolSetXlsxUdfCachePolicyRequest,
  ): ProtocolXlsxUdfCachePolicyInfo {
    return session.call<ProtocolXlsxUdfCachePolicyInfo>({
      ...command,
      operation: "setXlsxUdfCachePolicy",
    });
  },
  resumeXlsxUdfCalculation(
    session: XlsxRuntime,
    command: ProtocolResumeXlsxUdfCalculationRequest,
  ): ProtocolXlsxUdfCalculationResult {
    return session.call<ProtocolXlsxUdfCalculationResult>({
      ...command,
      operation: "resumeXlsxUdfCalculation",
    });
  },
  cancelXlsxUdfCalculation(
    session: XlsxRuntime,
    command: ProtocolCancelXlsxUdfCalculationRequest,
  ): ProtocolXlsxUdfCancelResult {
    return session.call<ProtocolXlsxUdfCancelResult>({
      ...command,
      operation: "cancelXlsxUdfCalculation",
    });
  },
  upsertXlsxCustomObject(
    session: XlsxRuntime,
    command: ProtocolUpsertCustomObjectRequest,
  ): ProtocolCustomObjectMutationResult {
    return session.call<ProtocolCustomObjectMutationResult>({
      ...command,
      operation: "upsertXlsxCustomObject",
    });
  },
  deleteXlsxCustomObject(
    session: XlsxRuntime,
    command: ProtocolDeleteCustomObjectRequest,
  ): ProtocolCustomObjectDeleteResult {
    return session.call<ProtocolCustomObjectDeleteResult>({
      ...command,
      operation: "deleteXlsxCustomObject",
    });
  },
  duplicateXlsxCustomObject(
    session: XlsxRuntime,
    command: ProtocolDuplicateCustomObjectRequest,
  ): ProtocolCustomObjectMutationResult {
    return session.call<ProtocolCustomObjectMutationResult>({
      ...command,
      operation: "duplicateXlsxCustomObject",
    });
  },
  listXlsxCustomObjects(
    session: XlsxRuntime,
    command: ProtocolListCustomObjectsRequest,
  ): ProtocolCustomObjectListResult {
    return session.call<ProtocolCustomObjectListResult>({
      ...command,
      operation: "listXlsxCustomObjects",
    });
  },
};
