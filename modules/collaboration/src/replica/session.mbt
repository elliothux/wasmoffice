///|
pub const MaxReplicaInputBytes : Int32 = 16_777_216

///|
pub const MaxReplicaAttachments : Int32 = 16

///|
pub const MaxReplicaOutputs : Int32 = 16

///|
pub(all) suberror ReplicaError {
  ReplicaError(code~ : String, message~ : String)
}

///|
pub struct ReplicaSession {
  mut closed : Bool
  mut format : String
  mut replica_id : String
  mut generation : String
  mut actor_id : String
  mut xlsx : @xlsx.XlsxCollabWorkbook?
  mut docx : @docx.DocxCollabDoc?
  mut pptx : @pptx_pdf.PptxCollabEngine?
  mut pdf : @pptx_pdf.PdfCollabEngine?
  mut op_counter : UInt64
  mut lamport : UInt64
}

///|
pub fn ReplicaSession::new() -> ReplicaSession {
  {
    closed: false,
    format: "",
    replica_id: "r1",
    generation: "1",
    actor_id: "a1",
    xlsx: None,
    docx: None,
    pptx: None,
    pdf: None,
    op_counter: 0UL,
    lamport: 0UL,
  }
}

///|
pub fn ReplicaSession::close(self : ReplicaSession) -> Unit {
  if self.closed {
    return
  }
  self.closed = true
  self.format = ""
  self.xlsx = None
  self.docx = None
  self.pptx = None
  self.pdf = None
}

///|
fn json_obj(pairs : Array[(String, Json)]) -> Json {
  let map : Map[String, Json] = Map([])
  for p in pairs {
    map[p.0] = p.1
  }
  Json(map)
}

///|
fn get_fields(json : Json) -> Map[String, Json] raise ReplicaError {
  guard json is Object(map) else {
    raise ReplicaError(code="invalid-operation", message="Expected JSON object")
  }
  map
}

///|
fn req_str(
  fields : Map[String, Json],
  key : String,
) -> String raise ReplicaError {
  match fields.get(key) {
    Some(String(s)) => s
    _ =>
      raise ReplicaError(
        code="invalid-operation",
        message="Missing or invalid string field: \{key}",
      )
  }
}

///|
fn opt_str(
  fields : Map[String, Json],
  key : String,
  fallback : String,
) -> String raise ReplicaError {
  match fields.get(key) {
    None | Some(Null) => fallback
    Some(String(s)) => s
    _ =>
      raise ReplicaError(
        code="invalid-operation",
        message="Invalid string field: \{key}",
      )
  }
}

///|
fn req_int(
  fields : Map[String, Json],
  key : String,
) -> Int32 raise ReplicaError {
  match fields.get(key) {
    Some(Number(v, ..)) => {
      let i = v.to_int()
      guard v >= -2147483648.0 && v <= 2147483647.0 && i.to_double() == v else {
        raise ReplicaError(
          code="invalid-operation",
          message="Invalid int32 field: \{key}",
        )
      }
      i
    }
    _ =>
      raise ReplicaError(
        code="invalid-operation",
        message="Missing or invalid int32 field: \{key}",
      )
  }
}

///|
fn opt_int(
  fields : Map[String, Json],
  key : String,
  fallback : Int32,
) -> Int32 raise ReplicaError {
  match fields.get(key) {
    None | Some(Null) => fallback
    Some(_) => req_int(fields, key)
  }
}

///|
fn opt_u64(
  fields : Map[String, Json],
  key : String,
  fallback : UInt64,
) -> UInt64 raise ReplicaError {
  match fields.get(key) {
    None | Some(Null) => fallback
    Some(Number(v, ..)) => {
      let i = v.to_int64()
      guard v >= 0.0 && v <= 9007199254740991.0 && i.to_double() == v else {
        raise ReplicaError(
          code="invalid-operation",
          message="Invalid u64 number field: \{key}",
        )
      }
      i.reinterpret_as_uint64()
    }
    Some(String(s)) =>
      @protocol.parse_u64_decimal(s) catch {
        @protocol.FrameError(message~, ..) =>
          raise ReplicaError(code="invalid-operation", message~)
      }
    _ =>
      raise ReplicaError(
        code="invalid-operation",
        message="Invalid u64 field: \{key}",
      )
  }
}

///|
fn opt_num(
  fields : Map[String, Json],
  key : String,
  fallback : Double,
) -> Double raise ReplicaError {
  match fields.get(key) {
    None | Some(Null) => fallback
    Some(Number(v, ..)) => {
      guard !v.is_nan() && !v.is_inf() else {
        raise ReplicaError(
          code="invalid-operation",
          message="Non-finite number field: \{key}",
        )
      }
      v
    }
    _ =>
      raise ReplicaError(
        code="invalid-operation",
        message="Invalid number field: \{key}",
      )
  }
}

///|
fn read_slot(inputs : Array[Bytes], slot : Int32) -> Bytes raise ReplicaError {
  guard slot >= 0 && slot < inputs.length() else {
    raise ReplicaError(
      code="invalid-operation",
      message="Input attachment slot out of range: \{slot}",
    )
  }
  inputs[slot]
}

///|
fn validate_inputs(inputs : Array[Bytes]) -> Unit raise ReplicaError {
  guard inputs.length() <= MaxReplicaAttachments else {
    raise ReplicaError(
      code="limit-exceeded",
      message="Too many input attachments",
    )
  }
  let mut total = 0L
  for part in inputs {
    total += part.length().to_int64()
    guard total <= MaxReplicaInputBytes.to_int64() else {
      raise ReplicaError(
        code="limit-exceeded",
        message="Input attachments exceed budget",
      )
    }
  }
}

///|
fn msg_type_from_str(s : String) -> @protocol.FrameMsgType raise ReplicaError {
  match s.to_lower() {
    "hello" => Hello
    "welcome" => Welcome
    "sync" => Sync
    "tx" => Tx
    "ack" => Ack
    "gap" => Gap
    "reject" => Reject
    "presence" => Presence
    "chunk" => Chunk
    _ =>
      raise ReplicaError(
        code="unsupported",
        message="Unknown WOCB msgType: \{s}",
      )
  }
}

///|
fn msg_type_to_str(t : @protocol.FrameMsgType) -> String {
  match t {
    Hello => "hello"
    Welcome => "welcome"
    Sync => "sync"
    Tx => "tx"
    Ack => "ack"
    Gap => "gap"
    Reject => "reject"
    Presence => "presence"
    Chunk => "chunk"
  }
}

///|
fn handle_encode_frame(
  fields : Map[String, Json],
  inputs : Array[Bytes],
) -> (Json, Array[Bytes]) raise ReplicaError {
  let msg_type = msg_type_from_str(req_str(fields, "msgType"))
  let meta = fields.get("meta").unwrap_or(json_obj([]))
  let body = match fields.get("bodySlot") {
    None | Some(Null) => b""
    Some(_) => read_slot(inputs, req_int(fields, "bodySlot"))
  }
  let encoded = @protocol.encode_frame(msg_type, meta, body) catch {
    @protocol.FrameError(code~, message~) =>
      raise ReplicaError(code=code.as_str(), message~)
  }
  (
    json_obj([
      ("byteLength", Json(encoded.length().to_double())),
      ("outputCount", Json(1)),
    ]),
    [encoded],
  )
}

///|
fn handle_decode_frame(
  fields : Map[String, Json],
  inputs : Array[Bytes],
) -> (Json, Array[Bytes]) raise ReplicaError {
  let slot = opt_int(fields, "frameSlot", 0)
  let raw = read_slot(inputs, slot)
  let frame = @protocol.decode_frame(raw) catch {
    @protocol.FrameError(code~, message~) =>
      raise ReplicaError(code=code.as_str(), message~)
  }
  (
    json_obj([
      ("msgType", Json(msg_type_to_str(frame.msg_type))),
      ("flags", Json(frame.flags.to_int().to_double())),
      ("meta", frame.meta),
      ("bodyLength", Json(frame.body.length().to_double())),
      ("extensionCount", Json(frame.extensions.length().to_double())),
      ("outputCount", Json(1)),
    ]),
    [frame.body],
  )
}

///|
fn ReplicaSession::next_op_ids(
  self : ReplicaSession,
  fields : Map[String, Json],
) -> (@crdt.OpId, UInt64) raise ReplicaError {
  self.op_counter += 1UL
  let counter = opt_u64(fields, "opCounter", self.op_counter)
  let lamport = opt_u64(fields, "lamport", self.lamport + 1UL)
  if lamport > self.lamport {
    self.lamport = lamport
  }
  (
    {
      replica_id: opt_str(fields, "replicaId", self.replica_id),
      counter,
      step: 0U,
    },
    lamport,
  )
}

///|
pub fn ReplicaSession::dispatch(
  self : ReplicaSession,
  request_json : String,
  inputs : Array[Bytes],
) -> (Json, Array[Bytes]) raise ReplicaError {
  guard !self.closed else {
    raise ReplicaError(code="closed-session", message="Session is closed")
  }
  validate_inputs(inputs)
  let parsed = @json.parse(request_json) catch {
    _ =>
      raise ReplicaError(
        code="invalid-operation",
        message="Invalid JSON request",
      )
  }
  let fields = get_fields(parsed)
  let op = req_str(fields, "operation")
  let (val, outputs) = match op {
    "encodeFrame" => handle_encode_frame(fields, inputs)
    "decodeFrame" => handle_decode_frame(fields, inputs)
    "openSession" => self.handle_open_session(fields)
    "sessionInfo" => self.handle_session_info()
    "xlsxAddSheet" => self.handle_xlsx_add_sheet(fields)
    "xlsxRenameSheet" => self.handle_xlsx_rename_sheet(fields)
    "xlsxInsertRows" => self.handle_xlsx_insert_rows(fields)
    "xlsxDeleteRows" => self.handle_xlsx_delete_rows(fields)
    "xlsxSetCell" => self.handle_xlsx_set_cell(fields)
    "xlsxSetFormula" => self.handle_xlsx_set_formula(fields)
    "xlsxEvalCell" => self.handle_xlsx_eval_cell(fields)
    "xlsxFormula" => self.handle_xlsx_formula(fields)
    "xlsxDigest" => self.handle_xlsx_digest()
    "docxInsertText" => self.handle_docx_insert_text(fields)
    "docxDeleteText" => self.handle_docx_delete_text(fields)
    "docxSplitParagraph" => self.handle_docx_split_para(fields)
    "docxCreateComment" => self.handle_docx_create_comment(fields)
    "docxReplyComment" => self.handle_docx_reply_comment(fields)
    "docxText" => self.handle_docx_text(fields)
    "docxEncodeStateVector" => self.handle_docx_encode_sv()
    "docxEncodeDiff" => self.handle_docx_encode_diff(fields, inputs)
    "docxDigest" => self.handle_docx_digest(fields)
    "pptxCreateNode" => self.handle_pptx_create_node(fields)
    "pptxMoveNode" => self.handle_pptx_move_node(fields)
    "pptxDeleteNode" => self.handle_pptx_delete_node(fields)
    "pptxSlideOrder" => self.handle_pptx_slide_order()
    "pptxDigest" => self.handle_pptx_digest()
    "pdfAddHighlight" => self.handle_pdf_add_highlight(fields)
    "pdfSetFormField" => self.handle_pdf_set_form_field(fields)
    "pdfCheckWriteAllowed" => self.handle_pdf_check_write_allowed(fields)
    "pdfExportStatus" => self.handle_pdf_export_status()
    _ =>
      raise ReplicaError(
        code="invalid-operation",
        message="Unknown collaboration operation: \{op}",
      )
  }
  guard outputs.length() <= MaxReplicaOutputs else {
    raise ReplicaError(
      code="limit-exceeded",
      message="Output attachment count exceeds limit",
    )
  }
  (val, outputs)
}
