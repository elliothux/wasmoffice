///|
const InputByteBudget : Int32 = 268435456

///|
const TagOk : Byte = b'\x00'

///|
const TagInvalidUtf8 : Byte = b'\x01'

///|
const TagClosed : Byte = b'\x02'

///|
const TagNotFound : Byte = b'\x03'

///|
let contexts : Map[Int32, @ffi_native.NativeHandle] = Map([])

///|
let next_id : Ref[Int32] = { val: 1, }

///|
let staged_attachments : Array[Bytes] = []

///|
let staged_total : Ref[Int32] = { val: 0, }

///|
fn tag_bytes(tag : Byte, payload : Bytes) -> Bytes {
  let out = FixedArray::make(1 + payload.length(), tag)
  if payload.length() > 0 {
    out.blit_from_bytesview(1, payload[:])
  }
  out.unsafe_reinterpret_as_bytes()
}

///|
fn format_from_code(code : Int32) -> @ffi_native.NativeFormat? {
  match code {
    0 => Some(@ffi_native.Inspect)
    1 => Some(@ffi_native.Docx)
    2 => Some(@ffi_native.Xlsx)
    3 => Some(@ffi_native.Pptx)
    4 => Some(@ffi_native.Pdf)
    5 => Some(@ffi_native.Importer)
    _ => None
  }
}

///|
#export_name("wo_mbt_abi_version")
pub fn wo_mbt_abi_version() -> Int32 {
  @ffi_native.native_abi_version()
}

///|
#export_name("wo_mbt_sdk_version")
pub fn wo_mbt_sdk_version() -> Bytes {
  @utf8.encode(@ffi_native.native_sdk_version())
}

///|
#export_name("wo_mbt_ctx_new")
pub fn wo_mbt_ctx_new(format_code : Int32) -> Int32 {
  guard format_from_code(format_code) is Some(format) else { return -1 }
  let id = next_id.val
  if id <= 0 || id == 2147483647 {
    return -1
  }
  next_id.val = id + 1
  contexts[id] = @ffi_native.native_new(format)
  id
}

///|
#export_name("wo_mbt_ctx_close")
pub fn wo_mbt_ctx_close(id : Int32) -> Int32 {
  guard contexts.get(id) is Some(handle) else { return -1 }
  handle.close()
  0
}

///|
#export_name("wo_mbt_ctx_destroy")
pub fn wo_mbt_ctx_destroy(id : Int32) -> Unit {
  if contexts.get(id) is Some(handle) {
    handle.close()
    contexts.remove(id)
  }
}

///|
#export_name("wo_mbt_ctx_is_closed")
pub fn wo_mbt_ctx_is_closed(id : Int32) -> Int32 {
  guard contexts.get(id) is Some(handle) else { return -1 }
  if handle.is_closed() {
    1
  } else {
    0
  }
}

///|
#export_name("wo_mbt_ctx_add_font")
pub fn wo_mbt_ctx_add_font(
  id : Int32,
  font_bytes : Bytes,
  identity_utf8 : Bytes,
) -> Bytes {
  guard contexts.get(id) is Some(handle) else {
    return tag_bytes(TagNotFound, @utf8.encode("Context handle not found"))
  }
  if handle.is_closed() {
    return tag_bytes(TagClosed, @utf8.encode("Context is closed"))
  }
  let identity = @utf8.decode(identity_utf8) catch {
    _ =>
      return tag_bytes(
        TagInvalidUtf8,
        @utf8.encode("Font identity is not valid UTF-8"),
      )
  }
  tag_bytes(TagOk, @utf8.encode(handle.add_font(font_bytes, identity)))
}

///|
#export_name("wo_mbt_stage_begin")
pub fn wo_mbt_stage_begin() -> Unit {
  staged_attachments.clear()
  staged_total.val = 0
}

///|
#export_name("wo_mbt_stage_push")
pub fn wo_mbt_stage_push(data : Bytes) -> Int32 {
  if data.length() > InputByteBudget - staged_total.val {
    return -1
  }
  staged_total.val += data.length()
  staged_attachments.push(data)
  0
}

///|
#export_name("wo_mbt_stage_clear")
pub fn wo_mbt_stage_clear() -> Unit {
  staged_attachments.clear()
  staged_total.val = 0
}

///|
fn take_staged_attachments() -> Array[Bytes] {
  let atts : Array[Bytes] = []
  for item in staged_attachments {
    atts.push(item)
  }
  staged_attachments.clear()
  staged_total.val = 0
  atts
}

///|
#export_name("wo_mbt_ctx_call_staged")
pub fn wo_mbt_ctx_call_staged(id : Int32, req_utf8 : Bytes) -> Bytes {
  let atts = take_staged_attachments()
  guard contexts.get(id) is Some(handle) else {
    return tag_bytes(TagNotFound, @utf8.encode("Context handle not found"))
  }
  if handle.is_closed() {
    return tag_bytes(TagClosed, @utf8.encode("Context is closed"))
  }
  let req = @utf8.decode(req_utf8) catch {
    _ =>
      return tag_bytes(
        TagInvalidUtf8,
        @utf8.encode("Request JSON is not valid UTF-8"),
      )
  }
  tag_bytes(TagOk, @utf8.encode(handle.call(req, attachments=atts)))
}

///|
#export_name("wo_mbt_ctx_take_output")
pub fn wo_mbt_ctx_take_output(id : Int32, slot : Int32) -> Bytes {
  guard contexts.get(id) is Some(handle) else { return Bytes::make(1, b'\x00') }
  match handle.take_output(slot) {
    None => Bytes::make(1, b'\x00')
    Some(payload) => tag_bytes(b'\x01', payload)
  }
}
