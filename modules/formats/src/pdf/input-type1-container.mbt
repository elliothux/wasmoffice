///|
fn type1_sections(
  bytes : Bytes,
  clear_length : Int32,
  private_length : Int32,
) -> (Bytes, Bytes) raise {
  guard bytes.length() <= 33554432 else {
    @failure.reject("limit-exceeded", "Type 1 font exceeds budget")
  }
  if bytes.has_prefix(b"\x80\x01") {
    return type1_pfb_sections(bytes)
  }
  guard clear_length > 0 &&
    clear_length <= bytes.length() &&
    private_length >= 4 &&
    private_length <= bytes.length() - clear_length else {
    @failure.reject("invalid-pdf", "Invalid Type 1 font section lengths")
  }
  let private_data = bytes[clear_length:clear_length + private_length]
  let preview = private_data[:private_data.length().min(32)]
    .iter()
    .filter(byte => !pdf_space(byte))
    .take(4)
    .collect()
  let encrypted = if preview.length() == 4 &&
    preview.all(byte => @syntax.pdf_hex_value(byte.to_int()) is Some(_)) {
    type1_hex_eexec(private_data)
  } else {
    private_data.to_owned()
  }
  (bytes[:clear_length].to_owned(), encrypted)
}

///|
fn type1_hex_eexec(data : BytesView) -> Bytes raise {
  let cipher = Buffer(capacity=data.length() / 2)
  let mut high = -1
  @pdfcore.sdk_check(data.length())
  for byte in data {
    if pdf_space(byte) {
      continue
    }
    guard @syntax.pdf_hex_value(byte.to_int()) is Some(nibble) else {
      @failure.reject("invalid-pdf", "Invalid hexadecimal Type 1 eexec")
    }
    if high < 0 {
      high = nibble
    } else {
      cipher.write_byte(((high << 4) | nibble).to_byte())
      high = -1
    }
  }
  guard high < 0 && cipher.length() >= 4 else {
    @failure.reject("invalid-pdf", "Truncated hexadecimal Type 1 eexec")
  }
  @pdfcore.sdk_decoded(cipher.length())
  cipher.to_bytes()
}

///|
fn type1_pfb_sections(bytes : Bytes) -> (Bytes, Bytes) raise {
  let clear = Buffer()
  let cipher = Buffer()
  let mut offset = 0
  let mut phase = 0
  while offset + 2 <= bytes.length() {
    @pdfcore.sdk_check(1)
    guard bytes[offset] == b'\x80' else {
      @failure.reject("invalid-pdf", "Invalid Type 1 PFB segment")
    }
    let kind = bytes[offset + 1]
    if kind == b'\x03' {
      guard offset + 2 == bytes.length() &&
        clear.length() > 0 &&
        cipher.length() >= 4 else {
        @failure.reject("invalid-pdf", "Invalid Type 1 PFB ending")
      }
      @pdfcore.sdk_decoded(clear.length() + cipher.length())
      return (clear.to_bytes(), cipher.to_bytes())
    }
    guard offset + 6 <= bytes.length() else {
      @failure.reject("invalid-pdf", "Truncated Type 1 PFB segment")
    }
    let length = bytes.unsafe_read_uint32_le(offset + 2)
    let start = offset + 6
    guard length <= (bytes.length() - start).reinterpret_as_uint() else {
      @failure.reject("invalid-pdf", "Type 1 PFB segment exceeds font")
    }
    offset = start + length.reinterpret_as_int()
    match kind {
      b'\x01' if phase == 0 => clear.write_bytesview(bytes[start:offset])
      b'\x01' => phase = 2
      b'\x02' if phase < 2 && clear.length() > 0 => {
        phase = 1
        cipher.write_bytesview(bytes[start:offset])
      }
      _ => @failure.reject("invalid-pdf", "Invalid Type 1 PFB segment order")
    }
  }
  @failure.reject("invalid-pdf", "Missing Type 1 PFB end marker")
}
