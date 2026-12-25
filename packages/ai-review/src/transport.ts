import type { TransactionFormat } from "@wasmoffice/web-core/transaction";
import type { UntrustedDocumentEnvelope } from "./policy.js";
import type { EgressSummary } from "./redaction.js";

export type AiStreamEvent =
  | { readonly type: "status"; readonly message: string }
  | { readonly type: "delta"; readonly text: string }
  | { readonly type: "done"; readonly summary?: string | undefined };

export interface AiProposalRequest {
  readonly format: TransactionFormat;
  readonly documentId: string;
  readonly revision: number;
  readonly selection: string;
  readonly selectionGeneration: number;
  readonly goal: string;
  readonly allowedTools: readonly string[];
  readonly egressSummary: EgressSummary;
  readonly outline: UntrustedDocumentEnvelope<unknown>;
  readonly scope: UntrustedDocumentEnvelope<readonly Record<string, unknown>[]>;
  readonly findings: UntrustedDocumentEnvelope<
    readonly Record<string, unknown>[]
  >;
}

export interface AiProposalResponse {
  readonly summary: string;
  readonly commands: readonly Readonly<Record<string, unknown>>[];
  readonly rationale?: string | undefined;
  readonly trackingAuthor?: string | undefined;
  readonly trackingDate?: string | undefined;
  readonly model?: string | undefined;
}

export interface AiTransportOptions {
  readonly signal: AbortSignal;
  readonly onEvent?: ((event: AiStreamEvent) => void) | undefined;
}

/** Host-provided, abortable transport contract. `@wasmoffice/ai-review` ships zero default network calls. */
export interface AiTransport {
  propose(
    request: AiProposalRequest,
    options: AiTransportOptions,
  ): Promise<AiProposalResponse>;
}
