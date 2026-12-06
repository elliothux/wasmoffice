///|
pub struct OutputBytes {
  parts : Array[Bytes?]
}

///|
pub fn OutputBytes::new() -> OutputBytes {
  { parts: [], }
}

///|
pub fn OutputBytes::clear(self : OutputBytes) -> Unit {
  self.parts.clear()
}

///|
pub fn OutputBytes::add(self : OutputBytes, bytes : Bytes) -> Int32 {
  let slot = self.parts.length()
  self.parts.push(Some(bytes))
  slot
}

///|
pub fn OutputBytes::take(self : OutputBytes, slot : Int32) -> Bytes? {
  guard self.parts.get(slot) is Some(Some(bytes)) else { return None }
  self.parts[slot] = None
  Some(bytes)
}

///|
pub fn OutputBytes::take_string(self : OutputBytes, slot : Int32) -> String? {
  guard self.take(slot) is Some(bytes) else { return None }
  // Each octet becomes one UTF-16 code unit. Only the low byte changes,
  // and each string owns its contents before the scratch buffer is reused.
  let chunk = bytes.length().min(4096)
  let scratch : FixedArray[Byte] = FixedArray::make(chunk * 2, 0)
  let mut result = ""
  for start = 0; start < bytes.length(); {
    let count = (bytes.length() - start).min(chunk)
    for i in 0..<count {
      scratch[i * 2] = bytes[start + i]
    }
    result += scratch
      .unsafe_reinterpret_as_bytes()
      .to_unchecked_string(length=count * 2)
    continue start + count
  }
  Some(result)
}
