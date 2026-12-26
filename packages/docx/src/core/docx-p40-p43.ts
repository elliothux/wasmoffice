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
  ProtocolApplyDocxProofingSuggestionRequest,
  ProtocolDocxEditResult,
  ProtocolDocxProofingScopeResult,
  ProtocolInsertDocxProviderCitationRequest,
  ProtocolInsertDocxProviderCitationResult,
  ProtocolPrepareDocxProofingScopeRequest,
  ProtocolValidateDocxProofingSuggestionsRequest,
  ProtocolValidateDocxProofingSuggestionsResult,
} from "./protocol.generated.js";
import type { DocxRuntime } from "./docx-session.js";

export const docxP40P43Commands = {
  prepareDocxProofingScope(
    session: DocxRuntime,
    command: ProtocolPrepareDocxProofingScopeRequest,
  ): ProtocolDocxProofingScopeResult {
    return session.call<ProtocolDocxProofingScopeResult>({
      ...command,
      operation: "prepareDocxProofingScope",
    });
  },
  validateDocxProofingSuggestions(
    session: DocxRuntime,
    command: ProtocolValidateDocxProofingSuggestionsRequest,
  ): ProtocolValidateDocxProofingSuggestionsResult {
    return session.call<ProtocolValidateDocxProofingSuggestionsResult>({
      ...command,
      operation: "validateDocxProofingSuggestions",
    });
  },
  applyDocxProofingSuggestion(
    session: DocxRuntime,
    command: ProtocolApplyDocxProofingSuggestionRequest,
  ): ProtocolDocxEditResult {
    return session.call<ProtocolDocxEditResult>({
      ...command,
      operation: "applyDocxProofingSuggestion",
    });
  },
  insertDocxProviderCitation(
    session: DocxRuntime,
    command: ProtocolInsertDocxProviderCitationRequest,
  ): ProtocolInsertDocxProviderCitationResult {
    return session.call<ProtocolInsertDocxProviderCitationResult>({
      ...command,
      operation: "insertDocxProviderCitation",
    });
  },
  upsertDocxCustomObject(
    session: DocxRuntime,
    command: ProtocolUpsertCustomObjectRequest,
  ): ProtocolCustomObjectMutationResult {
    return session.call<ProtocolCustomObjectMutationResult>({
      ...command,
      operation: "upsertDocxCustomObject",
    });
  },
  deleteDocxCustomObject(
    session: DocxRuntime,
    command: ProtocolDeleteCustomObjectRequest,
  ): ProtocolCustomObjectDeleteResult {
    return session.call<ProtocolCustomObjectDeleteResult>({
      ...command,
      operation: "deleteDocxCustomObject",
    });
  },
  duplicateDocxCustomObject(
    session: DocxRuntime,
    command: ProtocolDuplicateCustomObjectRequest,
  ): ProtocolCustomObjectMutationResult {
    return session.call<ProtocolCustomObjectMutationResult>({
      ...command,
      operation: "duplicateDocxCustomObject",
    });
  },
  listDocxCustomObjects(
    session: DocxRuntime,
    command: ProtocolListCustomObjectsRequest,
  ): ProtocolCustomObjectListResult {
    return session.call<ProtocolCustomObjectListResult>({
      ...command,
      operation: "listDocxCustomObjects",
    });
  },
};
