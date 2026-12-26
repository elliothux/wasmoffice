import type {
  ProtocolCustomObjectDeleteResult,
  ProtocolCustomObjectListResult,
  ProtocolCustomObjectMutationResult,
  ProtocolDeleteCustomObjectRequest,
  ProtocolDuplicateCustomObjectRequest,
  ProtocolListCustomObjectsRequest,
  ProtocolUpsertCustomObjectRequest,
} from "@wasmoffice/wasm/protocol-manifest";
import type { PptxRuntime } from "./pptx-p26-p28.js";

export type PptxP43Command =
  | ({
      operation: "upsertPptxCustomObject";
    } & ProtocolUpsertCustomObjectRequest)
  | ({
      operation: "deletePptxCustomObject";
    } & ProtocolDeleteCustomObjectRequest)
  | ({
      operation: "duplicatePptxCustomObject";
    } & ProtocolDuplicateCustomObjectRequest)
  | ({ operation: "listPptxCustomObjects" } & ProtocolListCustomObjectsRequest);

export const pptxP43Commands = {
  upsertPptxCustomObject(
    session: PptxRuntime,
    command: ProtocolUpsertCustomObjectRequest,
  ): ProtocolCustomObjectMutationResult {
    return session.call<ProtocolCustomObjectMutationResult>({
      ...command,
      operation: "upsertPptxCustomObject",
    });
  },
  deletePptxCustomObject(
    session: PptxRuntime,
    command: ProtocolDeleteCustomObjectRequest,
  ): ProtocolCustomObjectDeleteResult {
    return session.call<ProtocolCustomObjectDeleteResult>({
      ...command,
      operation: "deletePptxCustomObject",
    });
  },
  duplicatePptxCustomObject(
    session: PptxRuntime,
    command: ProtocolDuplicateCustomObjectRequest,
  ): ProtocolCustomObjectMutationResult {
    return session.call<ProtocolCustomObjectMutationResult>({
      ...command,
      operation: "duplicatePptxCustomObject",
    });
  },
  listPptxCustomObjects(
    session: PptxRuntime,
    command: ProtocolListCustomObjectsRequest,
  ): ProtocolCustomObjectListResult {
    return session.call<ProtocolCustomObjectListResult>({
      ...command,
      operation: "listPptxCustomObjects",
    });
  },
};
