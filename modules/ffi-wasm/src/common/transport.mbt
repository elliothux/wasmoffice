///|
/// Fixed 1-page (64 KiB) linear-memory staging transport for WasmGC foreign libraries.
///
/// GC-owned byte buffers never alias linear memory. Inputs are sealed upon push so
/// hosts cannot mutate already-submitted buffers.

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
pub struct StagingBytes {
  buf : FixedArray[Byte]
  mut frozen : Bool
}

///|
pub fn transport_new_bytes(length : Int32) -> StagingBytes {
  if length < 0 {
    panic()
  }
  { buf: FixedArray::make(length, b'\x00'), frozen: false, }
}

///|
pub fn transport_write_bytes(
  target : StagingBytes,
  offset : Int32,
  count : Int32,
) -> Unit {
  guard !target.frozen &&
    offset >= 0 &&
    count >= 0 &&
    count <= @wire_common.STAGING_BYTES &&
    offset <= target.buf.length() - count else {
    panic()
  }
  let aligned = count & -8
  for word in 0..<(aligned / 8) {
    let i = word * 8
    target.buf.unsafe_write_uint64_le(offset + i, load_word(i))
  }
  for i in aligned..<count {
    target.buf[offset + i] = load_octet(i)
  }
}

///|
pub fn transport_read_bytes(
  input : Bytes,
  offset : Int32,
  count : Int32,
) -> Unit {
  guard offset >= 0 &&
    count >= 0 &&
    count <= @wire_common.STAGING_BYTES &&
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
pub fn transport_byte_length(input : Bytes) -> Int32 {
  input.length()
}

///|
pub fn transport_new_inputs() -> @wire_common.InputList {
  @wire_common.InputList::new()
}

///|
pub fn transport_push_bytes(
  inputs : @wire_common.InputList,
  staged : StagingBytes,
) -> Unit {
  guard !staged.frozen else { panic() }
  staged.frozen = true
  inputs.push(staged.buf.unsafe_reinterpret_as_bytes())
}
