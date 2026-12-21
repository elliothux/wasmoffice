///|
/// JavaScript and Wasm share one 64 KiB linear-memory staging page for byte transfers.
/// GC-owned byte arrays never alias this page or retain its contents between calls.
let staging_bytes : Int32 = 65536

///|
extern "wasm" fn load_word(offset : Int32) -> UInt64 =
  #|(func (param i32) (result i64) (i64.load (local.get 0)))

///|
extern "wasm" fn store_word(offset : Int32, value : UInt64) -> Unit =
  #|(func (param i32 i64) (i64.store (local.get 0) (local.get 1)))

///|
extern "wasm" fn load_octet(offset : Int32) -> Byte =
  #|(func (param i32) (result i32) (i32.load8_u (local.get 0)))

///|
extern "wasm" fn store_octet(offset : Int32, value : Byte) -> Unit =
  #|(func (param i32 i32) (i32.store8 (local.get 0) (local.get 1)))

///|
pub fn abi_version() -> Int32 {
  @bridge_common.abi_version()
}

///|
pub fn abi_new_bytes(length : Int32) -> FixedArray[Byte] {
  @bridge_common.abi_new_bytes(length)
}

///|
pub fn abi_write_bytes(
  output : FixedArray[Byte],
  offset : Int32,
  count : Int32,
) -> Unit {
  guard offset >= 0 &&
    count >= 0 &&
    count <= staging_bytes &&
    offset <= output.length() - count else {
    panic()
  }
  let aligned = count & -8
  for word in 0..<(aligned / 8) {
    let i = word * 8
    output.unsafe_write_uint64_le(offset + i, load_word(i))
  }
  for i in aligned..<count {
    output[offset + i] = load_octet(i)
  }
}

///|
pub fn abi_read_bytes(input : Bytes, offset : Int32, count : Int32) -> Unit {
  guard offset >= 0 &&
    count >= 0 &&
    count <= staging_bytes &&
    offset <= input.length() - count else {
    panic()
  }
  let aligned = count & -8
  for word in 0..<(aligned / 8) {
    let i = word * 8
    store_word(i, input.unsafe_read_uint64_le(offset + i))
  }
  for i in aligned..<count {
    store_octet(i, input[offset + i])
  }
}

///|
pub fn abi_byte_length(input : Bytes) -> Int32 {
  @bridge_common.abi_byte_length(input)
}

///|
pub fn abi_new_inputs() -> @bridge_common.InputBytes {
  @bridge_common.abi_new_inputs()
}

///|
pub fn abi_push_bytes(
  inputs : @bridge_common.InputBytes,
  bytes : FixedArray[Byte],
) -> Unit {
  @bridge_common.abi_push_bytes(inputs, bytes)
}
