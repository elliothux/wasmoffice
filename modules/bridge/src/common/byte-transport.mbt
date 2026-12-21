///|
pub const InputByteBudget : Int32 = 268435456

///|
pub fn abi_new_bytes(length : Int32) -> FixedArray[Byte] {
  guard length >= 0 && length <= InputByteBudget else { panic() }
  FixedArray::make(length, 0)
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
pub fn InputBytes::push_owned(
  self : InputBytes,
  bytes : Bytes,
) -> Unit raise @failure.Failure {
  guard bytes.length() <= InputByteBudget - self.length else {
    @failure.reject("limit-exceeded", "Byte input exceeds budget")
  }
  self.parts.push(bytes)
  self.length += bytes.length()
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
