///|
priv struct AdobeCMap {
  vertical : Bool
  spaces : Array[(Int32, UInt32, UInt32)]
  cids : Array[(UInt32, UInt32, Int32)]
  unicode : Array[(UInt32, UInt32, Bytes)]
  parent : AdobeCMap?
}

///|
priv struct AdobeCMapReader {
  data : Bytes
  mut offset : Int32
}

///|
fn AdobeCMapReader::byte(self : AdobeCMapReader) -> Int32 raise {
  guard self.offset < self.data.length() else {
    @failure.reject("invalid-pdf", "Truncated predefined PDF CMap")
  }
  let value = self.data[self.offset].to_int()
  self.offset += 1
  value
}

///|
fn AdobeCMapReader::number(self : AdobeCMapReader) -> UInt32 raise {
  for value = 0U, count = 0; count < 5; {
    let byte = self.byte()
    let next = (value << 7) | (byte & 127).reinterpret_as_uint()
    if byte < 128 {
      return next
    }
    continue next, count + 1
  }
  @failure.reject("invalid-pdf", "Invalid predefined PDF CMap integer")
}

///|
fn AdobeCMapReader::fixed(self : AdobeCMapReader, size : Int32) -> UInt32 raise {
  let mut value = 0U
  for _ in 0..<size {
    value = (value << 8) | self.byte().reinterpret_as_uint()
  }
  value
}

///|
fn AdobeCMapReader::string(self : AdobeCMapReader) -> String raise {
  let size = self.number().reinterpret_as_int()
  guard size >= 0 && size <= self.data.length() - self.offset else {
    @failure.reject("invalid-pdf", "Invalid predefined PDF CMap string")
  }
  let result = StringBuilder()
  for _ in 0..<size {
    guard self.number().reinterpret_as_int().to_char() is Some(value) else {
      @failure.reject("invalid-pdf", "Invalid predefined PDF CMap character")
    }
    result.write_char(value)
  }
  result.to_string()
}

///|
fn AdobeCMapReader::raw(self : AdobeCMapReader, size : Int32) -> Bytes raise {
  guard size <= self.data.length() - self.offset else {
    @failure.reject("invalid-pdf", "Invalid predefined PDF CMap bytes")
  }
  let result = self.data[self.offset:self.offset + size].to_owned()
  self.offset += size
  result
}

///|
fn AdobeCMapReader::signed_bytes(
  self : AdobeCMapReader,
  size : Int32,
) -> Bytes raise {
  let groups : Array[Int32] = []
  for ;; {
    let byte = self.byte()
    groups.push(byte & 127)
    if byte < 128 {
      break
    }
    guard groups.length() < 19 else {
      @failure.reject("invalid-pdf", "Predefined PDF CMap delta exceeds width")
    }
  }
  let negative = groups.last().unwrap() & 1
  let mut bits = 0
  let mut buffer = 0
  let mut at = groups.length()
  let result = FixedArray::make(size, b'\x00')
  for i in 0..<size {
    while bits < 9 && at > 0 {
      at -= 1
      buffer = buffer | (groups[at] << bits)
      bits += 7
    }
    result[size - i - 1] = (((buffer >> 1) & 255) ^ (negative * 255)).to_byte()
    buffer = buffer >> 8
    bits = (bits - 8).max(0)
  }
  Bytes::from_array(result[:])
}

///|
fn adobe_cmap_add(bytes : Bytes, delta : Bytes, increment : UInt32) -> Bytes {
  let size = bytes.length()
  let out = FixedArray::make(size, b'\x00')
  let mut carry = increment
  for i in 0..<size {
    let at = size - i - 1
    let sum = bytes[at].to_uint() +
      (if delta.is_empty() { 0U } else { delta[at].to_uint() }) +
      (carry & 255)
    out[at] = sum.to_byte()
    carry = (carry >> 8) + (sum >> 8)
  }
  Bytes::from_array(out[:])
}

///|
let adobe_cmaps : Map[String, AdobeCMap] = Map([])

///|
fn adobe_cmap(name : String, depth~ : Int32 = 0) -> AdobeCMap? raise {
  if adobe_cmaps.get(name) is Some(cmap) {
    return Some(cmap)
  }
  let encoded = adobe_cmap_encoded_ja_ko(name)
  let encoded = if encoded.is_empty() {
    adobe_cmap_encoded_zh(name)
  } else {
    encoded
  }
  guard !encoded.is_empty() else { return None }
  let data = @base64.decode(encoded, ignore_whitespace=true)
  guard depth < 8 else {
    @failure.reject(
      "invalid-pdf", "Predefined PDF CMap inheritance exceeds budget",
    )
  }
  let reader : AdobeCMapReader = { data, offset: 0, }
  let vertical = (reader.byte() & 1) == 1
  let spaces = []
  let cids = []
  let unicode = []
  let mut parent = None
  while reader.offset < data.length() {
    let header = reader.byte()
    let kind = header >> 5
    if kind == 7 {
      let value = reader.string()
      if (header & 31) == 1 {
        parent = adobe_cmap(value, depth=depth + 1)
      }
      continue
    }
    let size = (header & 15) + 1
    let sequence = (header & 16) != 0
    let count = reader.number().reinterpret_as_int()
    guard count > 0 && count <= data.length() && kind <= 5 else {
      @failure.reject("invalid-pdf", "Invalid predefined PDF CMap records")
    }
    @pdfcore.sdk_check(count)
    let mut first = 0U
    let mut last = 0U
    let mut cid = 0
    let mut text = b""
    for i in 0..<count {
      first = if i == 0 {
        reader.fixed(if kind >= 4 { 2 } else { size })
      } else {
        last + 1 + (if kind >= 2 && sequence { 0U } else { reader.number() })
      }
      last = if kind == 2 || kind == 4 {
        first
      } else {
        first + reader.number()
      }
      match kind {
        0 => spaces.push((size, first, last))
        1 => ignore(reader.number())
        2 | 3 => {
          let value = reader.number()
          cid = if kind == 2 && i > 0 {
            let delta = (value >> 1).reinterpret_as_int()
            cid + 1 + (if (value & 1) == 0 { delta } else { -delta - 1 })
          } else {
            value.reinterpret_as_int()
          }
          cids.push((first, last, cid))
        }
        _ => {
          text = if kind == 4 && i > 0 {
            adobe_cmap_add(text, reader.signed_bytes(size), 1)
          } else {
            reader.raw(size)
          }
          unicode.push((first, last, text))
        }
      }
    }
  }
  cids.sort_by((a, b) => a.0.compare(b.0))
  unicode.sort_by((a, b) => a.0.compare(b.0))
  let cmap : AdobeCMap = { vertical, spaces, cids, unicode, parent, }
  adobe_cmaps[name] = cmap
  Some(cmap)
}

///|
fn[T] adobe_cmap_range(
  ranges : Array[(UInt32, UInt32, T)],
  code : UInt32,
) -> (UInt32, T)? {
  for low = 0, high = ranges.length(); low < high; {
    let mid = low + (high - low) / 2
    let (first, last, target) = ranges[mid]
    if code < first {
      continue low, mid
    } else if code > last {
      continue mid + 1, high
    } else {
      return Some((first, target))
    }
  }
  None
}

///|
fn AdobeCMap::cid(self : AdobeCMap, code : UInt32) -> Int32? {
  if adobe_cmap_range(self.cids, code) is Some((first, cid)) {
    Some(cid + (code - first).reinterpret_as_int())
  } else if self.parent is Some(parent) {
    parent.cid(code)
  } else {
    None
  }
}

///|
fn AdobeCMap::text(self : AdobeCMap, cid : UInt32) -> String? {
  if adobe_cmap_range(self.unicode, cid) is Some((first, base)) {
    let bytes = if first == cid {
      base
    } else {
      adobe_cmap_add(base, b"", cid - first)
    }
    try @utf16.decode(bytes, endianness=Big) catch {
      _ => None
    } noraise {
      text => if text.is_empty() { None } else { Some(text) }
    }
  } else if self.parent is Some(parent) {
    parent.text(cid)
  } else {
    None
  }
}

///|
fn AdobeCMap::accepts(self : AdobeCMap, size : Int32, code : UInt32) -> Bool {
  if self.spaces.is_empty() && self.parent is Some(parent) {
    parent.accepts(size, code)
  } else {
    self.spaces.any(range => {
      range.0 == size && code >= range.1 && code <= range.2
    })
  }
}

///|
fn AdobeCMap::codes(
  self : AdobeCMap,
  bytes : Bytes,
) -> Array[(Int32, Int32)] raise {
  let codes = []
  for offset = 0; offset < bytes.length(); {
    @pdfcore.sdk_check(1)
    let mut code = 0U
    let mut size = 0
    for i in 0..<(bytes.length() - offset).min(4) {
      code = (code << 8) | bytes[offset + i].to_uint()
      if self.accepts(i + 1, code) {
        size = i + 1
        break
      }
    }
    guard size > 0 else {
      @failure.reject(
        "invalid-pdf", "PDF text code is outside the predefined CMap codespace",
      )
    }
    codes.push((code.reinterpret_as_int(), size))
    continue offset + size
  }
  codes
}
