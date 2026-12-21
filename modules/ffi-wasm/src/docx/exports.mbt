///|
#export_name("abi_new_bytes")
pub fn abi_new_bytes(length : Int32) -> FixedArray[Byte] {
  @wasm.abi_new_bytes(length)
}

///|
#export_name("abi_write_bytes")
pub fn abi_write_bytes(
  bytes : FixedArray[Byte],
  offset : Int32,
  count : Int32,
) -> Unit {
  @wasm.abi_write_bytes(bytes, offset, count)
}

///|
#export_name("abi_read_bytes")
pub fn abi_read_bytes(bytes : Bytes, offset : Int32, count : Int32) -> Unit {
  @wasm.abi_read_bytes(bytes, offset, count)
}

///|
#export_name("abi_byte_length")
pub fn abi_byte_length(bytes : Bytes) -> Int32 {
  @wasm.abi_byte_length(bytes)
}

///|
#export_name("abi_new_inputs")
pub fn abi_new_inputs() -> @bridge_common.InputBytes {
  @wasm.abi_new_inputs()
}

///|
#export_name("abi_push_bytes")
pub fn abi_push_bytes(
  input : @bridge_common.InputBytes,
  bytes : FixedArray[Byte],
) -> Unit {
  @wasm.abi_push_bytes(input, bytes)
}

///|
#export_name("abi_version")
pub fn abi_version() -> Int32 {
  @wasm.abi_version()
}

///|
#export_name("docx_new")
pub fn new_context() -> @bridge.Context {
  @bridge.new_context()
}

///|
#export_name("docx_call")
pub fn call_wire(
  context : @bridge.Context,
  input : String,
  inputs : @bridge_common.InputBytes,
) -> String {
  @bridge.call(context, input, inputs=Some(inputs))
}

///|
#export_name("docx_add_font")
pub fn add_font(
  context : @bridge.Context,
  input : FixedArray[Byte],
  identity : String,
) -> String {
  @bridge.add_font(context, input, identity)
}

///|
#export_name("docx_output")
pub fn take_output(context : @bridge.Context, slot : Int32) -> Bytes? {
  @bridge.take_output(context, slot)
}

///|
#export_name("docx_close")
pub fn close(context : @bridge.Context) -> Unit {
  @bridge.close(context)
}
