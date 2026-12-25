import type {
  ProtocolCancelPdfIncrementalSignResult,
  ProtocolCommitPdfIncrementalSignResult,
  ProtocolExtractPdfSignatureMaterialResult,
  ProtocolPdfSignatureInfo,
  ProtocolPdfSignatureReportResult,
  ProtocolPreparePdfIncrementalSignResult,
} from "@wasmoffice/pdf/core";
import { DocumentError } from "@wasmoffice/wasm";
import type { NodeCallOptions } from "./io.js";
import type { Pdf } from "./pdf.js";
import { getSessionHandle, type NodeSessionHandle } from "./pool.js";

export type NodePdfByteIntegrity = "valid" | "invalid" | "unknown";
export type NodePdfIdentityTrust = "trusted" | "untrusted" | "unknown";
export type NodePdfRevocationStatus = "good" | "revoked" | "unknown";

export interface NodePdfCertificateSummary {
  readonly subject: string;
  readonly issuer: string;
  readonly serialNumber?: string | undefined;
  readonly validFrom?: string | undefined;
  readonly validTo?: string | undefined;
  readonly fingerprintSha256?: string | undefined;
}

export interface NodePdfSignatureVerificationResult {
  readonly byteIntegrity: NodePdfByteIntegrity;
  readonly identityTrust: NodePdfIdentityTrust;
  readonly signingTime: string | null;
  readonly revocationStatus: NodePdfRevocationStatus;
  readonly certificateSummary: NodePdfCertificateSummary | null;
  readonly reason?: string | undefined;
}

export interface NodePdfSignatureVerifier {
  readonly id: string;
  readonly name: string;
  verify(
    material: ProtocolExtractPdfSignatureMaterialResult,
    signal: AbortSignal,
  ): Promise<NodePdfSignatureVerificationResult>;
}

/** Signing input passed to host signer; private keys never enter the engine. */
export interface NodePdfSignMaterial {
  readonly requestId: string;
  readonly sourceDigest: string;
  readonly revision: number;
  readonly byteRange: readonly number[];
  readonly reservedContentsBytes: number;
  readonly digestSha256: string;
  readonly signedData: Uint8Array;
  readonly filter?: string | undefined;
  readonly subFilter?: string | undefined;
  readonly reason?: string | undefined;
  readonly location?: string | undefined;
  readonly signerName?: string | undefined;
  readonly signingTime?: string | undefined;
}

export interface NodePdfSigner {
  readonly id: string;
  readonly name: string;
  sign(material: NodePdfSignMaterial, signal: AbortSignal): Promise<Uint8Array>;
}

export interface NodeVerifiedPdfSignature extends ProtocolPdfSignatureInfo {
  readonly verification: NodePdfSignatureVerificationResult;
}

export interface NodePdfSignaturesReport extends Omit<
  ProtocolPdfSignatureReportResult,
  "signatures"
> {
  readonly verifierAvailable: boolean;
  readonly signatures: readonly NodeVerifiedPdfSignature[];
}

export interface NodeInspectSignaturesOptions extends NodeCallOptions {
  readonly verifier?: NodePdfSignatureVerifier | undefined;
  readonly digestOnly?: boolean | undefined;
  readonly maxMaterialBytes?: number | undefined;
  readonly timeoutMs?: number | undefined;
}

export interface NodeIncrementalSignOptions extends NodeCallOptions {
  readonly fieldName?: string | undefined;
  readonly pageId?: string | undefined;
  readonly rect?: readonly number[] | undefined;
  readonly reason?: string | undefined;
  readonly location?: string | undefined;
  readonly signerName?: string | undefined;
  readonly signingTime?: string | undefined;
  readonly filter?: string | undefined;
  readonly subFilter?: string | undefined;
  readonly docMdpP?: number | undefined;
  readonly reservedContentsBytes?: number | undefined;
  readonly timeoutMs?: number | undefined;
  readonly maxResponseBytes?: number | undefined;
  readonly requestId?: string | undefined;
  readonly hasUnsavedEdits?: boolean | undefined;
}

const DEFAULT_VERIFY_TIMEOUT_MS = 15_000;
const DEFAULT_SIGN_TIMEOUT_MS = 60_000;
const DEFAULT_MAX_MATERIAL_BYTES = 16 * 1024 * 1024;
const DEFAULT_MAX_SIGNATURE_BYTES = 128 * 1024;

function requirePdfHandle(pdf: Pdf): NodeSessionHandle {
  const handle = getSessionHandle(pdf);
  if (!handle || handle.format !== "pdf") {
    throw new DocumentError(
      "invalid-operation",
      "Expected an open PDF session",
      "",
      -1,
      "input",
    );
  }
  return handle;
}

function unknownVerification(
  reason: string,
  byteIntegrity: NodePdfByteIntegrity = "unknown",
): NodePdfSignatureVerificationResult {
  return Object.freeze({
    byteIntegrity,
    identityTrust: "unknown",
    signingTime: null,
    revocationStatus: "unknown",
    certificateSummary: null,
    reason,
  });
}

async function withTimeout<T>(
  timeoutMs: number,
  externalSignal: AbortSignal | undefined,
  task: (signal: AbortSignal) => Promise<T>,
): Promise<T> {
  externalSignal?.throwIfAborted();
  const controller = new AbortController();
  const onExternal = () => controller.abort(externalSignal?.reason);
  externalSignal?.addEventListener("abort", onExternal, { once: true });
  const timer = setTimeout(
    () =>
      controller.abort(new Error(`Operation timed out after ${timeoutMs}ms`)),
    timeoutMs,
  );
  try {
    return await new Promise<T>((resolve, reject) => {
      const onAbort = () =>
        reject(
          controller.signal.reason instanceof Error
            ? controller.signal.reason
            : new Error("Operation cancelled"),
        );
      controller.signal.addEventListener("abort", onAbort, { once: true });
      task(controller.signal).then(
        (value) => {
          controller.signal.removeEventListener("abort", onAbort);
          resolve(value);
        },
        (error: unknown) => {
          controller.signal.removeEventListener("abort", onAbort);
          reject(error);
        },
      );
    });
  } finally {
    clearTimeout(timer);
    externalSignal?.removeEventListener("abort", onExternal);
  }
}

/**
 * Inspects PDF signature fields and optionally invokes a host verifier.
 * Missing/offline verifiers always yield `"unknown"` trust and revocation, never `"valid"`.
 */
export async function inspectAndVerifyPdfSignatures(
  pdf: Pdf,
  options?: NodeInspectSignaturesOptions,
): Promise<NodePdfSignaturesReport> {
  const handle = requirePdfHandle(pdf);
  const revision = handle.revision;
  const report = await handle.executeRaw<ProtocolPdfSignatureReportResult>(
    { operation: "inspectPdfSignatures", revision },
    options,
  );
  const verifier = options?.verifier;
  const timeoutMs = options?.timeoutMs ?? DEFAULT_VERIFY_TIMEOUT_MS;
  const maxBytes = options?.maxMaterialBytes ?? DEFAULT_MAX_MATERIAL_BYTES;
  const signatures: NodeVerifiedPdfSignature[] = [];

  for (const entry of report.signatures) {
    options?.signal?.throwIfAborted();
    if (entry.kind !== "digital-signature") {
      signatures.push(
        Object.freeze({
          ...entry,
          verification: unknownVerification(
            entry.kind === "visual-mark"
              ? "Visual signature mark only"
              : "Empty signature field",
          ),
        }),
      );
      continue;
    }
    if (!verifier) {
      signatures.push(
        Object.freeze({
          ...entry,
          verification: unknownVerification(
            "No signature verifier configured; trust and revocation are unknown",
            entry.structureStatus === "invalid" ? "invalid" : "unknown",
          ),
        }),
      );
      continue;
    }
    if (entry.structureStatus !== "valid") {
      signatures.push(
        Object.freeze({
          ...entry,
          verification: unknownVerification(
            entry.reason || "Signature structure could not be validated",
            entry.structureStatus === "invalid" ? "invalid" : "unknown",
          ),
        }),
      );
      continue;
    }
    try {
      const material =
        await handle.executeRaw<ProtocolExtractPdfSignatureMaterialResult>(
          {
            operation: "extractPdfSignatureMaterial",
            revision,
            signatureId: entry.id,
            index: entry.index,
            ...(options?.digestOnly !== undefined
              ? { digestOnly: options.digestOnly }
              : {}),
            maxBytes,
          },
          options,
        );
      if (handle.revision !== revision) {
        throw new Error("PDF revision changed during verification");
      }
      const raw = await withTimeout(timeoutMs, options?.signal, (signal) =>
        verifier.verify(material, signal),
      );
      const byteIntegrity: NodePdfByteIntegrity =
        raw.byteIntegrity === "valid" || raw.byteIntegrity === "invalid"
          ? raw.byteIntegrity
          : "unknown";
      const identityTrust: NodePdfIdentityTrust =
        raw.identityTrust === "trusted" || raw.identityTrust === "untrusted"
          ? raw.identityTrust
          : "unknown";
      const revocationStatus: NodePdfRevocationStatus =
        raw.revocationStatus === "good" || raw.revocationStatus === "revoked"
          ? raw.revocationStatus
          : "unknown";
      signatures.push(
        Object.freeze({
          ...entry,
          verification: Object.freeze({
            byteIntegrity,
            identityTrust,
            signingTime: raw.signingTime ?? entry.signingTime ?? null,
            revocationStatus,
            certificateSummary: raw.certificateSummary,
            ...(raw.reason !== undefined ? { reason: raw.reason } : {}),
          }),
        }),
      );
    } catch (error) {
      if (options?.signal?.aborted) throw error;
      signatures.push(
        Object.freeze({
          ...entry,
          verification: unknownVerification(
            `Verification unavailable: ${error instanceof Error ? error.message : String(error)}`,
          ),
        }),
      );
    }
  }

  return Object.freeze({
    revision: report.revision,
    fileSize: report.fileSize,
    sourceDigest: report.sourceDigest,
    hasUnsavedEdits: report.hasUnsavedEdits,
    encrypted: report.encrypted,
    certified: report.certified,
    hasSignature: report.hasSignature,
    warnings: Object.freeze([...report.warnings]),
    verifierAvailable: verifier !== undefined,
    signatures: Object.freeze(signatures),
  });
}

/**
 * Incrementally signs a PDF copy via a host signer without mutating the source session.
 * Cancels and discards the prepared candidate on any error, timeout, oversize output, or revision mismatch.
 */
export async function signPdfIncrementally(
  pdf: Pdf,
  signer: NodePdfSigner,
  options?: NodeIncrementalSignOptions,
): Promise<ProtocolCommitPdfIncrementalSignResult> {
  const handle = requirePdfHandle(pdf);
  if (options?.hasUnsavedEdits) {
    throw new DocumentError(
      "invalid-operation",
      "Save pending edits as a verified baseline before incremental signing",
      "",
      -1,
      "input",
    );
  }
  options?.signal?.throwIfAborted();
  const revision = handle.revision;
  const inspection = await handle.executeRaw<ProtocolPdfSignatureReportResult>(
    { operation: "inspectPdfSignatures", revision },
    options,
  );
  if (inspection.encrypted) {
    throw new DocumentError(
      "encrypted-input",
      "Encrypted PDFs cannot be incrementally signed",
      "",
      -1,
      "input",
    );
  }
  if (inspection.hasUnsavedEdits) {
    throw new DocumentError(
      "invalid-operation",
      "Save pending edits as a verified baseline before incremental signing",
      "",
      -1,
      "input",
    );
  }
  if (
    inspection.signatures.some(
      (entry) =>
        entry.kind === "digital-signature" &&
        entry.permissionLevel === "no-changes",
    )
  ) {
    throw new DocumentError(
      "protected-content",
      "Document certification forbids additional signatures",
      "",
      -1,
      "input",
    );
  }

  const prepared =
    await handle.executeRaw<ProtocolPreparePdfIncrementalSignResult>(
      {
        operation: "preparePdfIncrementalSign",
        revision,
        ...(options?.fieldName !== undefined
          ? { fieldName: options.fieldName }
          : {}),
        ...(options?.pageId !== undefined ? { pageId: options.pageId } : {}),
        ...(options?.rect !== undefined ? { rect: options.rect } : {}),
        ...(options?.reason !== undefined ? { reason: options.reason } : {}),
        ...(options?.location !== undefined
          ? { location: options.location }
          : {}),
        ...(options?.signerName !== undefined
          ? { signerName: options.signerName }
          : {}),
        ...(options?.signingTime !== undefined
          ? { signingTime: options.signingTime }
          : {}),
        ...(options?.filter !== undefined ? { filter: options.filter } : {}),
        ...(options?.subFilter !== undefined
          ? { subFilter: options.subFilter }
          : {}),
        ...(options?.docMdpP !== undefined ? { docMdpP: options.docMdpP } : {}),
        ...(options?.reservedContentsBytes !== undefined
          ? { reservedContentsBytes: options.reservedContentsBytes }
          : {}),
        ...(options?.requestId !== undefined
          ? { requestId: options.requestId }
          : {}),
      },
      options,
    );

  const cancelCandidate = async () => {
    await handle
      .executeRaw<ProtocolCancelPdfIncrementalSignResult>({
        operation: "cancelPdfIncrementalSign",
        revision: prepared.revision,
        requestId: prepared.requestId,
      })
      .catch(() => undefined);
  };

  try {
    const maxAllowedBytes = Math.min(
      prepared.reservedContentsBytes,
      options?.maxResponseBytes ?? DEFAULT_MAX_SIGNATURE_BYTES,
    );
    const der = await withTimeout(
      options?.timeoutMs ?? DEFAULT_SIGN_TIMEOUT_MS,
      options?.signal,
      (signal) =>
        signer.sign(
          Object.freeze({
            requestId: prepared.requestId,
            sourceDigest: prepared.sourceDigest,
            revision: prepared.revision,
            byteRange: Object.freeze([...prepared.byteRange]),
            reservedContentsBytes: prepared.reservedContentsBytes,
            digestSha256: prepared.digestSha256,
            signedData: prepared.signedDataSlot.slice(),
            ...(options?.filter !== undefined
              ? { filter: options.filter }
              : {}),
            ...(options?.subFilter !== undefined
              ? { subFilter: options.subFilter }
              : {}),
            ...(options?.reason !== undefined
              ? { reason: options.reason }
              : {}),
            ...(options?.location !== undefined
              ? { location: options.location }
              : {}),
            ...(options?.signerName !== undefined
              ? { signerName: options.signerName }
              : {}),
            ...(options?.signingTime !== undefined
              ? { signingTime: options.signingTime }
              : {}),
          }),
          signal,
        ),
    );
    if (handle.revision !== prepared.revision) {
      throw new DocumentError(
        "stale-revision",
        "PDF revision changed before committing signature",
        "",
        -1,
        "input",
      );
    }
    if (!(der instanceof Uint8Array) || der.byteLength === 0) {
      throw new DocumentError(
        "invalid-operation",
        "Signer returned empty or invalid DER signature bytes",
        "",
        -1,
        "input",
      );
    }
    if (der.byteLength > maxAllowedBytes) {
      throw new DocumentError(
        "limit-exceeded",
        `Signature exceeds allowed byte capacity (${der.byteLength} > ${maxAllowedBytes})`,
        "",
        -1,
        "input",
      );
    }
    return await handle.executeRaw<ProtocolCommitPdfIncrementalSignResult>(
      {
        operation: "commitPdfIncrementalSign",
        revision: prepared.revision,
        requestId: prepared.requestId,
        sourceDigest: prepared.sourceDigest,
        signatureDer: der.slice(),
      },
      options,
    );
  } catch (error) {
    await cancelCandidate();
    throw error;
  }
}
