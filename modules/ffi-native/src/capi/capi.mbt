///|
/// Single-runtime native C ABI registry dispatching into isolated format slots.

///|
const TAG_OK : Byte = b'\x00'

///|
const TAG_INVALID_UTF8 : Byte = b'\x01'

///|
const TAG_CLOSED : Byte = b'\x02'

///|
const TAG_NOT_FOUND : Byte = b'\x03'

///|
priv enum SlotKind {
  Docx(@docx.DocxSlot)
  Xlsx(@xlsx.XlsxSlot)
  Pptx(@pptx.PptxSlot)
  Pdf(@pdf.PdfSlot)
}

///|
priv struct NativeContext {
  kind : SlotKind
  mut closed : Bool
}

///|
let contexts : Map[Int32, NativeContext] = Map([])

///|
let cancels : @wire_common.CancelRegistry = @wire_common.CancelRegistry::new()

///|
let next_id : Ref[Int32] = { val: 1, }

///|
fn tag_bytes(tag : Byte, payload : Bytes) -> Bytes {
  let out = FixedArray::make(1 + payload.length(), tag)
  if payload.length() > 0 {
    out.blit_from_bytesview(1, payload[:])
  }
  out.unsafe_reinterpret_as_bytes()
}

///|
fn slot_for_format(format_code : Int32) -> SlotKind? {
  match format_code {
    1 => Some(Docx(@docx.DocxSlot::new()))
    2 => Some(Xlsx(@xlsx.XlsxSlot::new()))
    3 => Some(Pptx(@pptx.PptxSlot::new()))
    4 => Some(Pdf(@pdf.PdfSlot::new()))
    _ => None
  }
}

///|
fn close_slot(kind : SlotKind) -> Unit {
  match kind {
    Docx(slot) => slot.close()
    Xlsx(slot) => slot.close()
    Pptx(slot) => slot.close()
    Pdf(slot) => slot.close()
  }
}

///|
fn take_latest_slot_output(kind : SlotKind) -> Bytes? {
  match kind {
    Docx(slot) => slot.take_latest_output()
    Xlsx(slot) => slot.take_latest_output()
    Pptx(slot) => slot.take_latest_output()
    Pdf(slot) => slot.take_latest_output()
  }
}

///|
fn dispatch_slot(
  kind : SlotKind,
  cmd : String,
  obj : Map[String, Json],
  inputs : @wire_common.InputList,
) -> String {
  match kind {
    Docx(slot) => slot.dispatch(cmd, obj, inputs, cancels)
    Xlsx(slot) => slot.dispatch(cmd, obj, inputs, cancels)
    Pptx(slot) => slot.dispatch(cmd, obj, inputs, cancels)
    Pdf(slot) => slot.dispatch(cmd, obj, inputs, cancels)
  }
}

///|
#export_name("wo_mbt_abi_version")
pub fn wo_mbt_abi_version() -> Int32 {
  @wire_common.ABI_VERSION
}

///|
#export_name("wo_mbt_ctx_new")
pub fn wo_mbt_ctx_new(format_code : Int32) -> Int32 {
  guard slot_for_format(format_code) is Some(kind) else { return -1 }
  let id = @wire_common.alloc_handle(contexts, next_id)
  if id <= 0 {
    return -1
  }
  contexts[id] = { kind, closed: false, }
  id
}

///|
#export_name("wo_mbt_ctx_close")
pub fn wo_mbt_ctx_close(id : Int32) -> Int32 {
  guard contexts.get(id) is Some(ctx) else { return -1 }
  ctx.closed = true
  close_slot(ctx.kind)
  0
}

///|
#export_name("wo_mbt_ctx_destroy")
pub fn wo_mbt_ctx_destroy(id : Int32) -> Unit {
  if contexts.get(id) is Some(ctx) {
    ctx.closed = true
    close_slot(ctx.kind)
    contexts.remove(id)
  }
}

///|
#export_name("wo_mbt_ctx_call")
pub fn wo_mbt_ctx_call(
  id : Int32,
  req_utf8 : Bytes,
  input_bytes : Bytes,
  has_input : Int32,
) -> Bytes {
  guard contexts.get(id) is Some(ctx) else {
    return tag_bytes(TAG_NOT_FOUND, @utf8.encode("context handle not found"))
  }
  if ctx.closed {
    return tag_bytes(TAG_CLOSED, @utf8.encode("context is closed"))
  }
  let req = @utf8.decode(req_utf8) catch {
    _ =>
      return tag_bytes(
        TAG_INVALID_UTF8,
        @utf8.encode("request JSON is not valid UTF-8"),
      )
  }
  let (cmd, obj) = match @wire_common.parse_command_request(req) {
    Ok(pair) => pair
    Err(msg) =>
      return tag_bytes(
        TAG_OK,
        @utf8.encode(@wire_common.err_json(InvalidTarget, msg)),
      )
  }
  let inputs = @wire_common.InputList::new()
  if has_input != 0 {
    inputs.push(input_bytes)
  }
  let response = dispatch_slot(ctx.kind, cmd, obj, inputs)
  tag_bytes(TAG_OK, @utf8.encode(response))
}

///|
#export_name("wo_mbt_ctx_take_latest_output")
pub fn wo_mbt_ctx_take_latest_output(id : Int32) -> Bytes {
  guard contexts.get(id) is Some(ctx) else { return Bytes::make(1, b'\x00') }
  match take_latest_slot_output(ctx.kind) {
    None => Bytes::make(1, b'\x00')
    Some(payload) => tag_bytes(b'\x01', payload)
  }
}

///|
#export_name("wo_mbt_cancel_new")
pub fn wo_mbt_cancel_new() -> Int32 {
  cancels.create()
}

///|
#export_name("wo_mbt_cancel_trigger")
pub fn wo_mbt_cancel_trigger(cancel_id : Int32, reason_utf8 : Bytes) -> Int32 {
  let reason = @utf8.decode(reason_utf8) catch { _ => "cancelled" }
  cancels.trigger(cancel_id, reason)
}

///|
#export_name("wo_mbt_cancel_free")
pub fn wo_mbt_cancel_free(cancel_id : Int32) -> Int32 {
  cancels.free(cancel_id)
}
