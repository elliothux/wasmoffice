///|
fn p27_put16(out : FixedArray[Byte], offset : Int32, value : Int32) -> Unit {
  out[offset] = (value & 255).to_byte()
  out[offset + 1] = ((value >> 8) & 255).to_byte()
}

///|
fn p27_put32(out : FixedArray[Byte], offset : Int32, value : UInt32) -> Unit {
  out[offset] = (value & 255U).to_byte()
  out[offset + 1] = ((value >> 8) & 255U).to_byte()
  out[offset + 2] = ((value >> 16) & 255U).to_byte()
  out[offset + 3] = ((value >> 24) & 255U).to_byte()
}

///|
fn p27_build_zip(entries : Array[(String, Bytes, Bool)]) -> Bytes {
  let local_parts : Array[Bytes] = []
  let central_parts : Array[Bytes] = []
  let mut offset = 0
  for entry in entries {
    let (name, raw, deflate) = entry
    let encoded = @utf8.encode(name)
    let payload = if deflate {
      @flate.deflate_all_split(raw, level=6)
    } else {
      raw
    }
    let crc = @checksum.crc32(raw)
    let lh = FixedArray::make(30 + encoded.length(), b'\x00')
    p27_put32(lh, 0, 0x04034b50U)
    p27_put16(lh, 4, 20)
    p27_put16(lh, 6, 0x800)
    p27_put16(lh, 8, if deflate { 8 } else { 0 })
    p27_put32(lh, 14, crc)
    p27_put32(lh, 18, payload.length().reinterpret_as_uint())
    p27_put32(lh, 22, raw.length().reinterpret_as_uint())
    p27_put16(lh, 26, encoded.length())
    lh.blit_from_bytesview(30, encoded)
    local_parts.push(Bytes::from_array(lh))
    local_parts.push(payload)
    let cd = FixedArray::make(46 + encoded.length(), b'\x00')
    p27_put32(cd, 0, 0x02014b50U)
    p27_put16(cd, 4, 20)
    p27_put16(cd, 6, 20)
    p27_put16(cd, 8, 0x800)
    p27_put16(cd, 10, if deflate { 8 } else { 0 })
    p27_put32(cd, 16, crc)
    p27_put32(cd, 20, payload.length().reinterpret_as_uint())
    p27_put32(cd, 24, raw.length().reinterpret_as_uint())
    p27_put16(cd, 28, encoded.length())
    p27_put32(cd, 42, offset.reinterpret_as_uint())
    cd.blit_from_bytesview(46, encoded)
    central_parts.push(Bytes::from_array(cd))
    offset += 30 + encoded.length() + payload.length()
  }
  let mut central_len = 0
  for part in central_parts {
    central_len += part.length()
  }
  let end = FixedArray::make(22, b'\x00')
  p27_put32(end, 0, 0x06054b50U)
  p27_put16(end, 8, entries.length())
  p27_put16(end, 10, entries.length())
  p27_put32(end, 12, central_len.reinterpret_as_uint())
  p27_put32(end, 16, offset.reinterpret_as_uint())
  let mut total = central_len + end.length()
  for part in local_parts {
    total += part.length()
  }
  let out = FixedArray::make(total, b'\x00')
  let mut pos = 0
  for part in local_parts {
    out.blit_from_bytesview(pos, part)
    pos += part.length()
  }
  for part in central_parts {
    out.blit_from_bytesview(pos, part)
    pos += part.length()
  }
  out.blit_from_bytesview(pos, Bytes::from_array(end))
  Bytes::from_array(out)
}
