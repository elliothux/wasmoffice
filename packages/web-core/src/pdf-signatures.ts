export type PdfSignatureByteIntegrity = "valid" | "invalid" | "unknown";
export type PdfSignatureIdentityTrust = "trusted" | "untrusted" | "unknown";
export type PdfSignatureRevocationStatus = "good" | "revoked" | "unknown";

export interface PdfCertificateSummary {
  readonly subject: string;
  readonly issuer: string;
  readonly serialNumber?: string | undefined;
  readonly validFrom?: string | undefined;
  readonly validTo?: string | undefined;
  readonly fingerprintSha256?: string | undefined;
}

export interface PdfSignatureVerificationResult {
  readonly byteIntegrity: PdfSignatureByteIntegrity;
  readonly identityTrust: PdfSignatureIdentityTrust;
  readonly signingTime: string | null;
  readonly revocationStatus: PdfSignatureRevocationStatus;
  readonly certificateSummary: PdfCertificateSummary | null;
  readonly reason?: string | undefined;
}

export interface PdfSignatureSummaryEntry {
  readonly id: string;
  readonly index: number;
  readonly kind: string;
  readonly fieldName: string;
  readonly pageId: string | null;
  readonly rect: readonly number[] | null;
  readonly filter: string | null;
  readonly subFilter: string | null;
  readonly name: string | null;
  readonly signingReason: string | null;
  readonly location: string | null;
  readonly signingTime: string | null;
  readonly byteRange: readonly number[] | null;
  readonly contentsLength: number;
  readonly coveredLength: number;
  readonly coversFullDocument: boolean;
  readonly incrementalUpdatesAfter: boolean;
  readonly uncoveredTailBytes: number;
  readonly permissionLevel: string;
  readonly hasDocMdp: boolean;
  readonly docMdpP: number | null;
  readonly hasFieldMdp: boolean;
  readonly fieldMdpAction: string | null;
  readonly hasPermsRef: boolean;
  readonly structureStatus: string;
  readonly reason: string;
}

export interface PdfSignatureReportData {
  readonly revision: number;
  readonly fileSize: number;
  readonly sourceDigest: string;
  readonly hasUnsavedEdits: boolean;
  readonly encrypted: boolean;
  readonly certified: boolean;
  readonly hasSignature: boolean;
  readonly signatures: readonly PdfSignatureSummaryEntry[];
  readonly warnings: readonly string[];
}

export interface PdfSignatureMaterial {
  readonly signatureId: string;
  readonly index: number;
  readonly filter: string | null;
  readonly subFilter: string | null;
  readonly name: string | null;
  readonly signingReason: string | null;
  readonly location: string | null;
  readonly signingTime: string | null;
  readonly byteRange: readonly number[];
  readonly coveredLength: number;
  readonly coversFullDocument: boolean;
  readonly incrementalUpdatesAfter: boolean;
  readonly permissionLevel: string;
  readonly structureStatus: string;
  readonly reason: string;
  readonly digestSha256: string;
  readonly digestOnly: boolean;
  readonly contentsSlot: Uint8Array;
  readonly signedDataSlot: Uint8Array;
  readonly contentsBytes: number;
  readonly signedDataBytes: number;
}

export interface PdfSignatureVerifier {
  readonly id: string;
  readonly name: string;
  verify(
    material: PdfSignatureMaterial,
    signal: AbortSignal,
  ): Promise<PdfSignatureVerificationResult>;
}

/** Signing input passed to host signer; private keys never enter the engine. */
export interface PdfSignMaterial {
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

export interface PdfSigner {
  readonly id: string;
  readonly name: string;
  sign(material: PdfSignMaterial, signal: AbortSignal): Promise<Uint8Array>;
}

export interface PdfVerifiedSignatureEntry extends PdfSignatureSummaryEntry {
  readonly verification: PdfSignatureVerificationResult;
}

export interface PdfInspectedSignaturesReport extends Omit<
  PdfSignatureReportData,
  "signatures"
> {
  readonly verifierAvailable: boolean;
  readonly signatures: readonly PdfVerifiedSignatureEntry[];
}

export interface PdfPreparedSignData {
  readonly requestId: string;
  readonly sourceDigest: string;
  readonly revision: number;
  readonly byteRange: readonly number[];
  readonly reservedContentsBytes: number;
  readonly digestSha256: string;
  readonly signedDataSlot: Uint8Array;
  readonly signedDataBytes: number;
}

export interface PdfCommittedSignData {
  readonly requestId: string;
  readonly sourceDigest: string;
  readonly revision: number;
  readonly byteRange: readonly number[];
  readonly contentsLength: number;
  readonly bytes: Uint8Array;
}

export interface PdfSignatureCorePort {
  getRevision(): number;
  hasUnsavedEdits(): boolean;
  inspectPdfSignatures(revision: number): Promise<PdfSignatureReportData>;
  extractPdfSignatureMaterial(request: {
    readonly revision: number;
    readonly signatureId: string;
    readonly index: number;
    readonly digestOnly?: boolean | undefined;
    readonly maxBytes?: number | undefined;
  }): Promise<PdfSignatureMaterial>;
  preparePdfIncrementalSign(request: {
    readonly revision: number;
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
    readonly requestId?: string | undefined;
  }): Promise<PdfPreparedSignData>;
  commitPdfIncrementalSign(request: {
    readonly revision: number;
    readonly requestId: string;
    readonly sourceDigest: string;
    readonly signatureDer: Uint8Array;
  }): Promise<PdfCommittedSignData>;
  cancelPdfIncrementalSign(request: {
    readonly revision?: number | undefined;
    readonly requestId?: string | undefined;
  }): Promise<{ readonly cancelled: boolean }>;
}

export interface InspectSignaturesOptions {
  readonly verifier?: PdfSignatureVerifier | undefined;
  readonly digestOnly?: boolean | undefined;
  readonly maxMaterialBytes?: number | undefined;
  readonly timeoutMs?: number | undefined;
  readonly signal?: AbortSignal | undefined;
}

export interface IncrementalSignOptions {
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
  readonly signal?: AbortSignal | undefined;
}

const DEFAULT_VERIFY_TIMEOUT_MS = 15_000;
const DEFAULT_SIGN_TIMEOUT_MS = 60_000;
const DEFAULT_MAX_MATERIAL_BYTES = 16 * 1024 * 1024;
const DEFAULT_MAX_SIGNATURE_BYTES = 128 * 1024;

export function unknownPdfVerification(
  reason: string,
  byteIntegrity: PdfSignatureByteIntegrity = "unknown",
): PdfSignatureVerificationResult {
  return Object.freeze({
    byteIntegrity,
    identityTrust: "unknown",
    signingTime: null,
    revocationStatus: "unknown",
    certificateSummary: null,
    reason,
  });
}

function normalizeVerification(
  raw: PdfSignatureVerificationResult,
  entry: PdfSignatureSummaryEntry,
): PdfSignatureVerificationResult {
  const byteIntegrity: PdfSignatureByteIntegrity =
    entry.structureStatus !== "valid"
      ? entry.structureStatus === "invalid"
        ? "invalid"
        : "unknown"
      : raw.byteIntegrity === "valid" || raw.byteIntegrity === "invalid"
        ? raw.byteIntegrity
        : "unknown";
  const identityTrust: PdfSignatureIdentityTrust =
    raw.identityTrust === "trusted" || raw.identityTrust === "untrusted"
      ? raw.identityTrust
      : "unknown";
  const revocationStatus: PdfSignatureRevocationStatus =
    raw.revocationStatus === "good" || raw.revocationStatus === "revoked"
      ? raw.revocationStatus
      : "unknown";
  const summary = raw.certificateSummary
    ? Object.freeze({
        subject: raw.certificateSummary.subject,
        issuer: raw.certificateSummary.issuer,
        ...(raw.certificateSummary.serialNumber !== undefined
          ? { serialNumber: raw.certificateSummary.serialNumber }
          : {}),
        ...(raw.certificateSummary.validFrom !== undefined
          ? { validFrom: raw.certificateSummary.validFrom }
          : {}),
        ...(raw.certificateSummary.validTo !== undefined
          ? { validTo: raw.certificateSummary.validTo }
          : {}),
        ...(raw.certificateSummary.fingerprintSha256 !== undefined
          ? { fingerprintSha256: raw.certificateSummary.fingerprintSha256 }
          : {}),
      })
    : null;
  return Object.freeze({
    byteIntegrity,
    identityTrust,
    signingTime: raw.signingTime ?? entry.signingTime ?? null,
    revocationStatus,
    certificateSummary: summary,
    ...(raw.reason !== undefined ? { reason: raw.reason } : {}),
  });
}

async function withTimeoutAbort<T>(
  timeoutMs: number,
  externalSignal: AbortSignal | undefined,
  run: (signal: AbortSignal) => Promise<T>,
): Promise<T> {
  if (externalSignal?.aborted) {
    throw new Error("Operation cancelled");
  }
  const controller = new AbortController();
  const onExternal = () => controller.abort(new Error("Operation cancelled"));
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
      run(controller.signal).then(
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
 * Trust and revocation remain `"unknown"` whenever a verifier is absent,
 * offline, or fails — never silently upgraded to `"valid"`/`"trusted"`.
 */
export async function inspectAndVerifyPdfSignatures(
  port: PdfSignatureCorePort,
  options?: InspectSignaturesOptions,
): Promise<PdfInspectedSignaturesReport> {
  options?.signal?.throwIfAborted();
  const revision = port.getRevision();
  const report = await port.inspectPdfSignatures(revision);
  const verifier = options?.verifier;
  const timeoutMs = options?.timeoutMs ?? DEFAULT_VERIFY_TIMEOUT_MS;
  const maxMaterialBytes =
    options?.maxMaterialBytes ?? DEFAULT_MAX_MATERIAL_BYTES;
  const verified: PdfVerifiedSignatureEntry[] = [];

  for (const entry of report.signatures) {
    options?.signal?.throwIfAborted();
    if (entry.kind !== "digital-signature") {
      verified.push(
        Object.freeze({
          ...entry,
          verification: unknownPdfVerification(
            entry.kind === "visual-mark"
              ? "Visual signature mark only"
              : "Empty signature field",
          ),
        }),
      );
      continue;
    }
    if (!verifier) {
      verified.push(
        Object.freeze({
          ...entry,
          verification: unknownPdfVerification(
            "No signature verifier configured; trust and revocation are unknown",
            entry.structureStatus === "invalid" ? "invalid" : "unknown",
          ),
        }),
      );
      continue;
    }
    if (entry.structureStatus !== "valid") {
      verified.push(
        Object.freeze({
          ...entry,
          verification: unknownPdfVerification(
            entry.reason || "Signature structure could not be validated",
            entry.structureStatus === "invalid" ? "invalid" : "unknown",
          ),
        }),
      );
      continue;
    }
    try {
      const material = await port.extractPdfSignatureMaterial({
        revision,
        signatureId: entry.id,
        index: entry.index,
        ...(options?.digestOnly !== undefined
          ? { digestOnly: options.digestOnly }
          : {}),
        maxBytes: maxMaterialBytes,
      });
      if (port.getRevision() !== revision) {
        throw new Error("PDF revision changed during signature verification");
      }
      const raw = await withTimeoutAbort(timeoutMs, options?.signal, (signal) =>
        verifier.verify(material, signal),
      );
      if (port.getRevision() !== revision) {
        throw new Error("PDF revision changed during signature verification");
      }
      verified.push(
        Object.freeze({
          ...entry,
          verification: normalizeVerification(raw, entry),
        }),
      );
    } catch (error) {
      const message = error instanceof Error ? error.message : String(error);
      if (options?.signal?.aborted) throw error;
      verified.push(
        Object.freeze({
          ...entry,
          verification: unknownPdfVerification(
            `Verification unavailable: ${message}`,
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
    signatures: Object.freeze(verified),
  });
}

/**
 * Produces an incrementally signed PDF copy using a host signer.
 * Discards the prepared candidate on cancel, timeout, oversize output,
 * revision mismatch, or signing failure without mutating the source session.
 */
export async function signPdfIncrementally(
  port: PdfSignatureCorePort,
  signer: PdfSigner | undefined,
  options?: IncrementalSignOptions,
): Promise<PdfCommittedSignData> {
  if (!signer) {
    throw new Error("No PDF signer is configured");
  }
  if (port.hasUnsavedEdits()) {
    throw new Error(
      "Save pending edits as a verified baseline before incremental signing",
    );
  }
  options?.signal?.throwIfAborted();
  const revision = port.getRevision();
  const inspection = await port.inspectPdfSignatures(revision);
  if (inspection.encrypted) {
    throw new Error("Encrypted PDFs cannot be incrementally signed");
  }
  if (inspection.hasUnsavedEdits) {
    throw new Error(
      "Save pending edits as a verified baseline before incremental signing",
    );
  }
  if (
    inspection.signatures.some(
      (entry) =>
        entry.kind === "digital-signature" &&
        entry.permissionLevel === "no-changes",
    )
  ) {
    throw new Error("Document certification forbids additional signatures");
  }
  options?.signal?.throwIfAborted();
  if (port.getRevision() !== revision) {
    throw new Error("PDF revision changed before preparing signature");
  }

  const prepared = await port.preparePdfIncrementalSign({
    revision,
    ...(options?.fieldName !== undefined
      ? { fieldName: options.fieldName }
      : {}),
    ...(options?.pageId !== undefined ? { pageId: options.pageId } : {}),
    ...(options?.rect !== undefined ? { rect: options.rect } : {}),
    ...(options?.reason !== undefined ? { reason: options.reason } : {}),
    ...(options?.location !== undefined ? { location: options.location } : {}),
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
  });

  const cancelBestEffort = async () => {
    await port
      .cancelPdfIncrementalSign({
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
    const signInput: PdfSignMaterial = Object.freeze({
      requestId: prepared.requestId,
      sourceDigest: prepared.sourceDigest,
      revision: prepared.revision,
      byteRange: Object.freeze([...prepared.byteRange]),
      reservedContentsBytes: prepared.reservedContentsBytes,
      digestSha256: prepared.digestSha256,
      signedData: prepared.signedDataSlot.slice(),
      ...(options?.filter !== undefined ? { filter: options.filter } : {}),
      ...(options?.subFilter !== undefined
        ? { subFilter: options.subFilter }
        : {}),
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
    });

    const signatureDer = await withTimeoutAbort(
      options?.timeoutMs ?? DEFAULT_SIGN_TIMEOUT_MS,
      options?.signal,
      (signal) => signer.sign(signInput, signal),
    );
    if (port.getRevision() !== prepared.revision) {
      throw new Error("PDF revision changed before committing signature");
    }
    if (
      !(signatureDer instanceof Uint8Array) ||
      signatureDer.byteLength === 0
    ) {
      throw new Error("Signer returned empty or invalid DER signature bytes");
    }
    if (signatureDer.byteLength > maxAllowedBytes) {
      throw new Error(
        `Signature exceeds allowed byte capacity (${signatureDer.byteLength} > ${maxAllowedBytes})`,
      );
    }
    return await port.commitPdfIncrementalSign({
      revision: prepared.revision,
      requestId: prepared.requestId,
      sourceDigest: prepared.sourceDigest,
      signatureDer: signatureDer.slice(),
    });
  } catch (error) {
    await cancelBestEffort();
    throw error;
  }
}
