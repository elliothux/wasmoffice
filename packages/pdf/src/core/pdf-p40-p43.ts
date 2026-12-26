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
  ProtocolApplyPdfOcrLayerRequest,
  ProtocolApplyPdfOcrLayerResult,
  ProtocolCancelPdfIncrementalSignRequest,
  ProtocolCancelPdfIncrementalSignResult,
  ProtocolClearPdfOcrLayerRequest,
  ProtocolClearPdfOcrLayerResult,
  ProtocolCommitPdfIncrementalSignRequest,
  ProtocolCommitPdfIncrementalSignResult,
  ProtocolExportSearchablePdfRequest,
  ProtocolExportSearchablePdfResult,
  ProtocolExtractPdfSignatureMaterialRequest,
  ProtocolExtractPdfSignatureMaterialResult,
  ProtocolInspectPdfSignaturesRequest,
  ProtocolPdfSignatureReportResult,
  ProtocolPreparePdfIncrementalSignRequest,
  ProtocolPreparePdfIncrementalSignResult,
} from "./protocol.generated.js";
import type { PdfRuntime } from "./pdf.js";

export type PdfP40P43Command =
  | ({ operation: "applyPdfOcrLayer" } & ProtocolApplyPdfOcrLayerRequest)
  | ({ operation: "clearPdfOcrLayer" } & ProtocolClearPdfOcrLayerRequest)
  | ({ operation: "exportSearchablePdf" } & ProtocolExportSearchablePdfRequest)
  | ({
      operation: "inspectPdfSignatures";
    } & ProtocolInspectPdfSignaturesRequest)
  | ({
      operation: "extractPdfSignatureMaterial";
    } & ProtocolExtractPdfSignatureMaterialRequest)
  | ({
      operation: "preparePdfIncrementalSign";
    } & ProtocolPreparePdfIncrementalSignRequest)
  | ({
      operation: "commitPdfIncrementalSign";
    } & ProtocolCommitPdfIncrementalSignRequest)
  | ({
      operation: "cancelPdfIncrementalSign";
    } & ProtocolCancelPdfIncrementalSignRequest)
  | ({ operation: "upsertPdfCustomObject" } & ProtocolUpsertCustomObjectRequest)
  | ({ operation: "deletePdfCustomObject" } & ProtocolDeleteCustomObjectRequest)
  | ({
      operation: "duplicatePdfCustomObject";
    } & ProtocolDuplicateCustomObjectRequest)
  | ({ operation: "listPdfCustomObjects" } & ProtocolListCustomObjectsRequest);

export type PdfP40P43Result<C extends PdfP40P43Command> = C extends {
  operation: "applyPdfOcrLayer";
}
  ? ProtocolApplyPdfOcrLayerResult
  : C extends { operation: "clearPdfOcrLayer" }
    ? ProtocolClearPdfOcrLayerResult
    : C extends { operation: "exportSearchablePdf" }
      ? ProtocolExportSearchablePdfResult
      : C extends { operation: "inspectPdfSignatures" }
        ? ProtocolPdfSignatureReportResult
        : C extends { operation: "extractPdfSignatureMaterial" }
          ? ProtocolExtractPdfSignatureMaterialResult
          : C extends { operation: "preparePdfIncrementalSign" }
            ? ProtocolPreparePdfIncrementalSignResult
            : C extends { operation: "commitPdfIncrementalSign" }
              ? ProtocolCommitPdfIncrementalSignResult
              : C extends { operation: "cancelPdfIncrementalSign" }
                ? ProtocolCancelPdfIncrementalSignResult
                : C extends {
                      operation:
                        "upsertPdfCustomObject" | "duplicatePdfCustomObject";
                    }
                  ? ProtocolCustomObjectMutationResult
                  : C extends { operation: "deletePdfCustomObject" }
                    ? ProtocolCustomObjectDeleteResult
                    : ProtocolCustomObjectListResult;

export const pdfP40P43Commands = {
  applyPdfOcrLayer(
    session: PdfRuntime,
    command: ProtocolApplyPdfOcrLayerRequest,
  ): ProtocolApplyPdfOcrLayerResult {
    return session.call<ProtocolApplyPdfOcrLayerResult>({
      ...command,
      operation: "applyPdfOcrLayer",
    });
  },
  clearPdfOcrLayer(
    session: PdfRuntime,
    command: ProtocolClearPdfOcrLayerRequest,
  ): ProtocolClearPdfOcrLayerResult {
    return session.call<ProtocolClearPdfOcrLayerResult>({
      ...command,
      operation: "clearPdfOcrLayer",
    });
  },
  exportSearchablePdf(
    session: PdfRuntime,
    command: ProtocolExportSearchablePdfRequest,
  ): ProtocolExportSearchablePdfResult {
    const raw = session.call<
      Omit<ProtocolExportSearchablePdfResult, "bytes"> & { bytes: number }
    >({ ...command, operation: "exportSearchablePdf" });
    return { ...raw, bytes: session.outputBytes(raw.bytes) };
  },
  inspectPdfSignatures(
    session: PdfRuntime,
    command: ProtocolInspectPdfSignaturesRequest,
  ): ProtocolPdfSignatureReportResult {
    return session.call<ProtocolPdfSignatureReportResult>({
      ...command,
      operation: "inspectPdfSignatures",
    });
  },
  extractPdfSignatureMaterial(
    session: PdfRuntime,
    command: ProtocolExtractPdfSignatureMaterialRequest,
  ): ProtocolExtractPdfSignatureMaterialResult {
    const raw = session.call<
      Omit<
        ProtocolExtractPdfSignatureMaterialResult,
        "contentsSlot" | "signedDataSlot"
      > & { contentsSlot: number; signedDataSlot: number }
    >({ ...command, operation: "extractPdfSignatureMaterial" });
    return {
      ...raw,
      contentsSlot: session.outputBytes(raw.contentsSlot),
      signedDataSlot: session.outputBytes(raw.signedDataSlot),
    };
  },
  preparePdfIncrementalSign(
    session: PdfRuntime,
    command: ProtocolPreparePdfIncrementalSignRequest,
  ): ProtocolPreparePdfIncrementalSignResult {
    const raw = session.call<
      Omit<ProtocolPreparePdfIncrementalSignResult, "signedDataSlot"> & {
        signedDataSlot: number;
      }
    >({ ...command, operation: "preparePdfIncrementalSign" });
    return { ...raw, signedDataSlot: session.outputBytes(raw.signedDataSlot) };
  },
  commitPdfIncrementalSign(
    session: PdfRuntime,
    command: ProtocolCommitPdfIncrementalSignRequest,
  ): ProtocolCommitPdfIncrementalSignResult {
    const raw = session.call<
      Omit<ProtocolCommitPdfIncrementalSignResult, "bytes"> & { bytes: number }
    >({ ...command, operation: "commitPdfIncrementalSign" });
    return { ...raw, bytes: session.outputBytes(raw.bytes) };
  },
  cancelPdfIncrementalSign(
    session: PdfRuntime,
    command: ProtocolCancelPdfIncrementalSignRequest,
  ): ProtocolCancelPdfIncrementalSignResult {
    return session.call<ProtocolCancelPdfIncrementalSignResult>({
      ...command,
      operation: "cancelPdfIncrementalSign",
    });
  },
  upsertPdfCustomObject(
    session: PdfRuntime,
    command: ProtocolUpsertCustomObjectRequest,
  ): ProtocolCustomObjectMutationResult {
    return session.call<ProtocolCustomObjectMutationResult>({
      ...command,
      operation: "upsertPdfCustomObject",
    });
  },
  deletePdfCustomObject(
    session: PdfRuntime,
    command: ProtocolDeleteCustomObjectRequest,
  ): ProtocolCustomObjectDeleteResult {
    return session.call<ProtocolCustomObjectDeleteResult>({
      ...command,
      operation: "deletePdfCustomObject",
    });
  },
  duplicatePdfCustomObject(
    session: PdfRuntime,
    command: ProtocolDuplicateCustomObjectRequest,
  ): ProtocolCustomObjectMutationResult {
    return session.call<ProtocolCustomObjectMutationResult>({
      ...command,
      operation: "duplicatePdfCustomObject",
    });
  },
  listPdfCustomObjects(
    session: PdfRuntime,
    command: ProtocolListCustomObjectsRequest,
  ): ProtocolCustomObjectListResult {
    return session.call<ProtocolCustomObjectListResult>({
      ...command,
      operation: "listPdfCustomObjects",
    });
  },
};
