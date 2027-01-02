///|
/// Shared G02 save-receipt JSON encoding and validation helpers for wire dispatchers.

///|
pub struct PendingSaveMeta {
  target : @sdk_common.SaveTarget
  version_id : @base.VersionId
  content_hash : String
  doc_id : @base.DocumentId
  source_id : String
}

///|
pub fn PendingSaveMeta::from_request(
  req : @sdk_common.SaveRequest,
) -> PendingSaveMeta {
  {
    target: req.target(),
    version_id: req.version_id(),
    content_hash: req.content_hash(),
    doc_id: req.doc_id(),
    source_id: req.source_id(),
  }
}

///|
pub fn parse_save_request_options(
  obj : Map[String, Json],
  default_copy_id : String,
  primary_target_id : String,
) -> Result[(@sdk_common.SaveTarget, Bool, String), String] {
  let target_kind = match opt_string(obj, "target") {
    Err(msg) => return Err(msg)
    Ok(None) | Ok(Some("copy")) => "copy"
    Ok(Some("primary")) => "primary"
    Ok(Some(other)) =>
      return Err("field 'target' must be 'copy' or 'primary', got '\{other}'")
  }
  let target_id_override = match opt_string(obj, "targetId") {
    Err(msg) => return Err(msg)
    Ok(v) => v
  }
  let save_target = if target_kind == "primary" {
    let tid = match target_id_override {
      Some(id) if !id.is_empty() => id
      _ => primary_target_id
    }
    @sdk_common.SaveTarget::Primary(tid)
  } else {
    let cid = match target_id_override {
      Some(id) if !id.is_empty() => id
      _ => default_copy_id
    }
    @sdk_common.SaveTarget::Copy(cid)
  }
  let track_receipt = match opt_bool(obj, "trackReceipt") {
    Err(msg) => return Err(msg)
    Ok(Some(flag)) => flag
    Ok(None) => target_kind == "primary"
  }
  Ok((save_target, track_receipt, target_kind))
}

///|
pub fn build_save_response_json(
  req : @sdk_common.SaveRequest,
  output_slot : Int32,
  byte_length : Int32,
  target_kind : String,
  is_dirty : Bool,
  saved_version : @base.VersionId?,
  incremental_suffix? : Bool,
) -> String {
  let seq_json = u64_json(req.request_seq())
  let ver_json = u64_json(req.version_id().value())
  let saved_json = match saved_version {
    Some(v) => u64_json(v.value())
    None => Json::null()
  }
  let fields : Map[String, Json] = {
    "outputSlot": i32_json(output_slot),
    "byteLength": i32_json(byte_length),
    "sourceVersion": u64_json(req.source_version()),
    "versionId": ver_json,
    "requestVersion": ver_json,
    "requestSeq": seq_json,
    "receiptId": seq_json,
    "target": Json::string(target_kind),
    "targetId": Json::string(req.target().target_id()),
    "contentHash": Json::string(req.content_hash()),
    "isDirty": Json::boolean(is_dirty),
    "savedVersion": saved_json,
  }
  if incremental_suffix is Some(flag) {
    fields["incrementalSuffix"] = Json::boolean(flag)
  }
  ok_json(Json::object(fields))
}

///|
pub fn require_receipt_seq(obj : Map[String, Json]) -> Result[UInt64, String] {
  match opt_uint64(obj, "receiptId") {
    Err(msg) => Err(msg)
    Ok(Some(seq)) => Ok(seq)
    Ok(None) =>
      match opt_uint64(obj, "requestSeq") {
        Err(msg) => Err(msg)
        Ok(Some(seq)) => Ok(seq)
        Ok(None) =>
          Err("missing required uint64 field 'receiptId' or 'requestSeq'")
      }
  }
}

///|
fn parse_save_outcome(
  obj : Map[String, Json],
) -> Result[@sdk_common.SaveOutcome, String] {
  let outcome_str = match require_string(obj, "outcome") {
    Ok(s) => s
    Err(msg) => return Err(msg)
  }
  if outcome_str == "confirmed" {
    return Ok(@sdk_common.SaveOutcome::Confirmed)
  }
  if outcome_str == "failed" {
    let reason = match opt_string(obj, "reason") {
      Ok(Some(s)) => s
      Ok(None) => "write failed"
      Err(msg) => return Err(msg)
    }
    return Ok(@sdk_common.SaveOutcome::Failed(reason~))
  }
  if outcome_str == "cancelled" {
    let reason = match opt_string(obj, "reason") {
      Ok(Some(s)) => s
      Ok(None) => "write cancelled"
      Err(msg) => return Err(msg)
    }
    return Ok(@sdk_common.SaveOutcome::Cancelled(reason~))
  }
  if outcome_str == "stream_incomplete" {
    let bytes_written = match opt_int32(obj, "bytesWritten") {
      Ok(Some(v)) if v >= 0 => v
      Ok(None) => 0
      Ok(_) => return Err("field 'bytesWritten' must be non-negative")
      Err(msg) => return Err(msg)
    }
    let total_bytes = match opt_int32(obj, "totalBytes") {
      Ok(Some(v)) if v >= 0 => v
      Ok(None) => 0
      Ok(_) => return Err("field 'totalBytes' must be non-negative")
      Err(msg) => return Err(msg)
    }
    return Ok(
      @sdk_common.SaveOutcome::StreamIncomplete(bytes_written~, total_bytes~),
    )
  }
  Err("invalid save outcome: '\{outcome_str}'")
}

///|
pub fn build_save_receipt(
  obj : Map[String, Json],
  request_seq : UInt64,
  pending : PendingSaveMeta?,
  default_copy_id : String,
  primary_target_id : String,
  doc_id : @base.DocumentId,
  source_id : String,
) -> Result[@sdk_common.SaveReceipt, String] {
  let outcome = match parse_save_outcome(obj) {
    Ok(o) => o
    Err(msg) => return Err(msg)
  }
  let target_kind_opt = match opt_string(obj, "target") {
    Ok(v) => v
    Err(msg) => return Err(msg)
  }
  let target_id_opt = match opt_string(obj, "targetId") {
    Ok(v) => v
    Err(msg) => return Err(msg)
  }
  let target = match target_kind_opt {
    Some("primary") => {
      let tid = match target_id_opt {
        Some(id) => id
        None => primary_target_id
      }
      @sdk_common.SaveTarget::Primary(tid)
    }
    Some("copy") => {
      let cid = match target_id_opt {
        Some(id) => id
        None =>
          match pending {
            Some(p) =>
              match p.target {
                Copy(existing) => existing
                Primary(_) => default_copy_id
              }
            None => default_copy_id
          }
      }
      @sdk_common.SaveTarget::Copy(cid)
    }
    Some(other) =>
      return Err("field 'target' must be 'copy' or 'primary', got '\{other}'")
    None =>
      match pending {
        Some(p) => p.target
        None => @sdk_common.SaveTarget::Primary(primary_target_id)
      }
  }
  let version_override = match opt_uint64(obj, "requestVersion") {
    Err(msg) => return Err(msg)
    Ok(Some(v)) => Some(@base.VersionId::new(v))
    Ok(None) =>
      match opt_uint64(obj, "versionId") {
        Err(msg) => return Err(msg)
        Ok(Some(v)) => Some(@base.VersionId::new(v))
        Ok(None) => None
      }
  }
  let version_id = match (version_override, pending) {
    (Some(v), _) => v
    (None, Some(p)) => p.version_id
    (None, None) => @base.VersionId::new(0UL)
  }
  let content_hash = match opt_string(obj, "contentHash") {
    Err(msg) => return Err(msg)
    Ok(Some(h)) => h
    Ok(None) =>
      match pending {
        Some(p) => p.content_hash
        None => ""
      }
  }
  let receipt_doc_id = match opt_uint64(obj, "docId") {
    Err(msg) => return Err(msg)
    Ok(Some(id)) => @base.DocumentId::new(id)
    Ok(None) =>
      match pending {
        Some(p) => p.doc_id
        None => doc_id
      }
  }
  let receipt_source_id = match opt_string(obj, "sourceId") {
    Err(msg) => return Err(msg)
    Ok(Some(s)) => s
    Ok(None) =>
      match pending {
        Some(p) => p.source_id
        None => source_id
      }
  }
  Ok(
    @sdk_common.SaveReceipt::new(
      request_seq~,
      doc_id=receipt_doc_id,
      source_id=receipt_source_id,
      target~,
      version_id~,
      content_hash~,
      outcome~,
    ),
  )
}

///|
pub fn ack_result_json(
  ack : @sdk_common.AckResult,
  is_dirty : Bool,
  saved_version : @base.VersionId?,
  pending_count : Int32,
) -> String {
  let (status, reason) = match ack {
    DirtyCleared => ("dirtyCleared", None)
    StillDirty(reason~) => ("stillDirty", Some(reason))
    RemainsClean(reason~) => ("remainsClean", Some(reason))
    Ignored(reason~) => ("ignored", Some(reason))
  }
  let saved_json = match saved_version {
    Some(v) => u64_json(v.value())
    None => Json::null()
  }
  ok_json(
    Json::object({
      "status": Json::string(status),
      "reason": opt_str_json(reason),
      "isDirty": Json::boolean(is_dirty),
      "savedVersion": saved_json,
      "pendingCount": i32_json(pending_count),
    }),
  )
}

///|
pub fn cancel_save_json(
  cancelled : Bool,
  is_dirty : Bool,
  saved_version : @base.VersionId?,
  pending_count : Int32,
) -> String {
  let saved_json = match saved_version {
    Some(v) => u64_json(v.value())
    None => Json::null()
  }
  ok_json(
    Json::object({
      "cancelled": Json::boolean(cancelled),
      "isDirty": Json::boolean(is_dirty),
      "savedVersion": saved_json,
      "pendingCount": i32_json(pending_count),
    }),
  )
}

///|
pub fn save_status_json(
  is_dirty : Bool,
  saved_version : @base.VersionId?,
  pending_count : Int32,
  version_id : @base.VersionId,
) -> String {
  let saved_json = match saved_version {
    Some(v) => u64_json(v.value())
    None => Json::null()
  }
  ok_json(
    Json::object({
      "isDirty": Json::boolean(is_dirty),
      "savedVersion": saved_json,
      "pendingCount": i32_json(pending_count),
      "versionId": u64_json(version_id.value()),
    }),
  )
}
