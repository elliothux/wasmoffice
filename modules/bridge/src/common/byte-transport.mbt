///|
/// JavaScript and Wasm share one temporary page for byte transfers. GC-owned
/// byte arrays never alias this page or retain its contents between calls.
let staging_bytes : Int32 = 65536

///|
const InputByteBudget : Int32 = 268435456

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
pub fn abi_new_bytes(length : Int32) -> FixedArray[Byte] {
  guard length >= 0 && length <= InputByteBudget else { panic() }
  FixedArray::make(length, 0)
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
  input.length()
}

///|
pub struct InputBytes {
  parts : Array[Bytes]
  mut length : Int32
}

///|
pub fn abi_new_inputs() -> InputBytes {
  { parts: [], length: 0, }
}

///|
pub fn abi_push_bytes(inputs : InputBytes, bytes : FixedArray[Byte]) -> Unit {
  guard bytes.length() <= InputByteBudget - inputs.length else { panic() }
  inputs.parts.push(bytes.unsafe_reinterpret_as_bytes())
  inputs.length += bytes.length()
}

///|
pub fn InputBytes::read(
  self : InputBytes,
  slot : RequestInt,
  ceiling : Int32,
) -> Bytes raise @failure.Failure {
  guard self.parts.get(slot.value) is Some(bytes) else {
    @failure.reject("invalid-operation", "Invalid byte attachment")
  }
  guard bytes.length() <= ceiling else {
    @failure.reject("limit-exceeded", "Byte input exceeds budget")
  }
  bytes
}
