///|
/// Shared P46 collaboration protocol types and budgets.
/// Wire-level 64-bit sequences, generations, and logical clocks use
/// `DecimalOffset64` so values cross JS/TS boundaries without precision loss.

///|
/// Default resource budgets for P46 collaboration framing and sync queues.
#derive(@json.FromJson, ToJson)
pub(all) struct CollaborationBudget {
  maxFrameBytes : RequestInt
  maxPresenceFrameBytes : RequestInt
  maxBatchSteps : RequestInt
  maxPendingBatches : RequestInt
  maxPendingBytes : RequestInt
  gapWaitMs : RequestInt
  maxDecodedNodes : RequestInt
  maxNestingDepth : RequestInt
  maxAttachmentBytes : RequestInt64
}

///|
pub extend CollaborationBudget with @json.FromJson::{from_json}

///|
pub extend CollaborationBudget with ToJson::{to_json}

///|
/// Logical identity of a single immutable operation inside a transaction.
#derive(@json.FromJson, ToJson)
pub(all) struct CollaborationOpId {
  replicaId : String
  counter : DecimalOffset64
  step : RequestInt
}

///|
pub extend CollaborationOpId with @json.FromJson::{from_json}

///|
pub extend CollaborationOpId with ToJson::{to_json}

///|
/// Document, generation, actor, and replica identity attached to a frame.
#derive(@json.FromJson, ToJson)
pub(all) struct CollaborationIdentity {
  tenantId : String
  documentId : String
  generation : DecimalOffset64
  actorId : String
  replicaId : String
}

///|
pub extend CollaborationIdentity with @json.FromJson::{from_json}

///|
pub extend CollaborationIdentity with ToJson::{to_json}

///|
/// Attachment manifest entry carried with a collaboration transaction.
#derive(@json.FromJson, ToJson)
pub(all) struct CollaborationAttachmentRef {
  id : String
  digest : String
  bytes : RequestInt64
  mimeType : String
}

///|
pub extend CollaborationAttachmentRef with @json.FromJson::{from_json}

///|
pub extend CollaborationAttachmentRef with ToJson::{to_json}

///|
/// Envelope metadata for a single auditable collaboration transaction (`TX`).
#derive(@json.FromJson, ToJson)
pub(all) struct CollaborationTxEnvelope {
  identity : CollaborationIdentity
  txId : String
  baseServerSeq : DecimalOffset64
  lamport : DecimalOffset64
  preds : Array[CollaborationOpId]
  stepCount : RequestInt
  digest : String
  targets : Array[String]
  attachments : Array[CollaborationAttachmentRef]
}

///|
pub extend CollaborationTxEnvelope with @json.FromJson::{from_json}

///|
pub extend CollaborationTxEnvelope with ToJson::{to_json}

///|
/// Durable server acknowledgment receipt for an accepted `TX`.
#derive(@json.FromJson, ToJson)
pub(all) struct CollaborationAckReceipt {
  tenantId : String
  documentId : String
  generation : DecimalOffset64
  txId : String
  digest : String
  serverSeq : DecimalOffset64
  duplicate : Bool
}

///|
pub extend CollaborationAckReceipt with @json.FromJson::{from_json}

///|
pub extend CollaborationAckReceipt with ToJson::{to_json}

///|
/// Gap request for missing transaction or receipt ranges.
#derive(@json.FromJson, ToJson)
pub(all) struct CollaborationGapRequest {
  documentId : String
  generation : DecimalOffset64
  fromServerSeq : DecimalOffset64
  toServerSeq : DecimalOffset64
  missingTxIds : Array[String]
}

///|
pub extend CollaborationGapRequest with @json.FromJson::{from_json}

///|
pub extend CollaborationGapRequest with ToJson::{to_json}

///|
/// Structured rejection returned when a frame or transaction cannot be integrated.
#derive(@json.FromJson, ToJson)
pub(all) struct CollaborationReject {
  code : String
  message : String
  retryable : Bool
  generation : DecimalOffset64
  txId : String?
  target : String?
  recovery : String
}

///|
pub extend CollaborationReject with @json.FromJson::{from_json}

///|
pub extend CollaborationReject with ToJson::{to_json}

///|
/// Conflict detail reported during merge or per-author undo/redo.
#derive(@json.FromJson, ToJson)
pub(all) struct CollaborationConflict {
  kind : String
  target : String
  location : String
  localTxId : String?
  peerReplicaId : String?
  reason : String
}

///|
pub extend CollaborationConflict with @json.FromJson::{from_json}

///|
pub extend CollaborationConflict with ToJson::{to_json}

///|
/// Summary of a committed local or remote transaction integration.
#derive(@json.FromJson, ToJson)
pub(all) struct CollaborationCommitSummary {
  documentId : String
  generation : DecimalOffset64
  revision : RequestInt
  serverSeq : DecimalOffset64
  affectedTargets : Array[String]
  dirtyRegions : Array[String]
  conflicts : Array[CollaborationConflict]
  attachmentChanges : Array[String]
}

///|
pub extend CollaborationCommitSummary with @json.FromJson::{from_json}

///|
pub extend CollaborationCommitSummary with ToJson::{to_json}
