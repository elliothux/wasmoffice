///|
#export_name("abi_new_bytes")
pub fn abi_new_bytes(length : Int32) -> FixedArray[Byte] {
  @common.abi_new_bytes(length)
}

///|
#export_name("abi_write_bytes")
pub fn abi_write_bytes(
  bytes : FixedArray[Byte],
  offset : Int32,
  count : Int32,
) -> Unit {
  @common.abi_write_bytes(bytes, offset, count)
}

///|
#export_name("abi_read_bytes")
pub fn abi_read_bytes(bytes : Bytes, offset : Int32, count : Int32) -> Unit {
  @common.abi_read_bytes(bytes, offset, count)
}

///|
#export_name("abi_byte_length")
pub fn abi_byte_length(bytes : Bytes) -> Int32 {
  @common.abi_byte_length(bytes)
}

///|
#export_name("abi_new_inputs")
pub fn abi_new_inputs() -> @common.InputBytes {
  @common.abi_new_inputs()
}

///|
#export_name("abi_push_bytes")
pub fn abi_push_bytes(
  input : @common.InputBytes,
  bytes : FixedArray[Byte],
) -> Unit {
  @common.abi_push_bytes(input, bytes)
}

///|
#export_name("abi_version")
pub fn abi_version() -> Int32 {
  @common.abi_version()
}

///|
#export_name("xlsx_call")
pub fn call_wire(
  context : Context,
  input : String,
  inputs : @common.InputBytes,
) -> String {
  call(context, input, inputs=Some(inputs))
}
