///|
pub fn abi_new_bytes(length : Int32) -> FixedArray[Byte] {
  @common.abi_new_bytes(length)
}

///|
pub fn abi_write_bytes(
  bytes : FixedArray[Byte],
  offset : Int32,
  count : Int32,
) -> Unit {
  @common.abi_write_bytes(bytes, offset, count)
}

///|
pub fn abi_read_bytes(bytes : Bytes, offset : Int32, count : Int32) -> Unit {
  @common.abi_read_bytes(bytes, offset, count)
}

///|
pub fn abi_byte_length(bytes : Bytes) -> Int32 {
  @common.abi_byte_length(bytes)
}

///|
pub fn abi_new_inputs() -> @common.InputBytes {
  @common.abi_new_inputs()
}

///|
pub fn abi_push_bytes(
  input : @common.InputBytes,
  bytes : FixedArray[Byte],
) -> Unit {
  @common.abi_push_bytes(input, bytes)
}

///|
pub fn abi_version() -> Int32 {
  @common.abi_version()
}

///|
pub fn docx_new() -> @docx.Context {
  @docx.new_context()
}

///|
pub fn docx_call(
  context : @docx.Context,
  input : String,
  inputs : @common.InputBytes,
) -> String {
  @docx.call_wire(context, input, inputs)
}

///|
pub fn docx_output(context : @docx.Context, slot : Int32) -> Bytes? {
  @docx.take_output(context, slot)
}

///|
pub fn docx_add_font(
  context : @docx.Context,
  input : FixedArray[Byte],
  identity : String,
) -> String {
  @docx.add_font(context, input, identity)
}

///|
pub fn docx_close(context : @docx.Context) -> Unit {
  @docx.close(context)
}

///|
pub fn xlsx_new() -> @xlsx.Context {
  @xlsx.new_context()
}

///|
pub fn xlsx_call(
  context : @xlsx.Context,
  input : String,
  inputs : @common.InputBytes,
) -> String {
  @xlsx.call_wire(context, input, inputs)
}

///|
pub fn xlsx_output(context : @xlsx.Context, slot : Int32) -> Bytes? {
  @xlsx.take_output(context, slot)
}

///|
pub fn xlsx_add_font(
  context : @xlsx.Context,
  input : FixedArray[Byte],
  identity : String,
) -> String {
  @xlsx.add_font(context, input, identity)
}

///|
pub fn xlsx_close(context : @xlsx.Context) -> Unit {
  @xlsx.close(context)
}

///|
pub fn pptx_new() -> @pptx.Context {
  @pptx.new_context()
}

///|
pub fn pptx_call(
  context : @pptx.Context,
  input : String,
  inputs : @common.InputBytes,
) -> String {
  @pptx.call_wire(context, input, inputs)
}

///|
pub fn pptx_output(context : @pptx.Context, slot : Int32) -> Bytes? {
  @pptx.take_output(context, slot)
}

///|
pub fn pptx_add_font(
  context : @pptx.Context,
  input : FixedArray[Byte],
  identity : String,
) -> String {
  @pptx.add_font(context, input, identity)
}

///|
pub fn pptx_close(context : @pptx.Context) -> Unit {
  @pptx.close(context)
}

///|
pub fn pdf_new() -> @pdf.Context {
  @pdf.new_context()
}

///|
pub fn pdf_call(
  context : @pdf.Context,
  input : String,
  inputs : @common.InputBytes,
) -> String {
  @pdf.call_wire(context, input, inputs)
}

///|
pub fn pdf_output(context : @pdf.Context, slot : Int32) -> Bytes? {
  @pdf.take_output(context, slot)
}

///|
pub fn pdf_add_font(
  context : @pdf.Context,
  input : FixedArray[Byte],
  identity : String,
) -> String {
  @pdf.add_font(context, input, identity)
}

///|
pub fn pdf_close(context : @pdf.Context) -> Unit {
  @pdf.close(context)
}
