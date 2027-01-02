///|
/// Lazy, version-checked read-only byte source with read-byte telemetry.
pub struct ByteSource {
  source_id : String
  total_size : Int32
  expected_version : UInt64
  priv current_version_fn : () -> UInt64
  priv read_at_fn : (Int32, Int32) -> Bytes raise @base.CoreError
  priv mut bytes_read : Int32
  priv mut read_count : Int32
}

///|
/// Wrap an immutable in-memory `Bytes` buffer as a versioned `ByteSource`.
pub fn ByteSource::from_bytes(
  bytes : Bytes,
  source_id~ : String = "memory",
  source_version~ : UInt64 = 1UL,
) -> ByteSource {
  let total_size = bytes.length()
  ByteSource::{
    source_id,
    total_size,
    expected_version: source_version,
    current_version_fn: () => source_version,
    read_at_fn: (offset, length) => {
      if offset < 0 || length < 0 || offset > total_size - length {
        raise @base.OutOfBounds(index=offset, len=total_size)
      }
      if length == 0 {
        b""
      } else {
        bytes[offset:offset + length].to_owned()
      }
    },
    bytes_read: 0,
    read_count: 0,
  }
}

///|
/// Wrap a random-access range reader as a versioned `ByteSource`.
pub fn ByteSource::from_range(
  source_id~ : String,
  total_size~ : Int32,
  source_version~ : UInt64,
  current_version~ : () -> UInt64,
  read_at~ : (Int32, Int32) -> Bytes raise @base.CoreError,
) -> ByteSource raise @base.CoreError {
  guard total_size >= 0 else {
    raise @base.OutOfBounds(index=total_size, len=0)
  }
  ByteSource::{
    source_id,
    total_size,
    expected_version: source_version,
    current_version_fn: current_version,
    read_at_fn: read_at,
    bytes_read: 0,
    read_count: 0,
  }
}

///|
/// Return the logical identifier of this source.
pub fn ByteSource::source_id(self : ByteSource) -> String {
  self.source_id
}

///|
/// Return the declared total byte length of this source.
pub fn ByteSource::length(self : ByteSource) -> Int32 {
  self.total_size
}

///|
/// Return the expected immutable source version pinned when this source was created.
pub fn ByteSource::expected_version(self : ByteSource) -> UInt64 {
  self.expected_version
}

///|
/// Return the current version reported by the backing source provider.
pub fn ByteSource::current_version(self : ByteSource) -> UInt64 {
  (self.current_version_fn)()
}

///|
/// Return the cumulative bytes read from the backing source.
pub fn ByteSource::bytes_read(self : ByteSource) -> Int32 {
  self.bytes_read
}

///|
/// Return the cumulative number of non-empty range reads performed.
pub fn ByteSource::read_count(self : ByteSource) -> Int32 {
  self.read_count
}

///|
/// Verify that the backing source version still matches `expected_version`.
pub fn ByteSource::verify_version(
  self : ByteSource,
) -> Unit raise @base.CoreError {
  let actual = (self.current_version_fn)()
  if actual != self.expected_version {
    raise @base.VersionMismatch(
      expected=self.expected_version,
      actual~,
      reason="source version changed for \{self.source_id}: expected \{self.expected_version}, got \{actual}",
    )
  }
}

///|
/// Read exactly `length` bytes starting at `offset`, checking source version and bounds.
pub fn ByteSource::read(
  self : ByteSource,
  offset : Int32,
  length : Int32,
) -> Bytes raise @base.CoreError {
  self.verify_version()
  if offset < 0 ||
    length < 0 ||
    offset > self.total_size ||
    length > self.total_size - offset {
    raise @base.CorruptFormat(
      part=self.source_id,
      reason="truncated archive byte range at offset \{offset}, length \{length} (size \{self.total_size})",
    )
  }
  if length == 0 {
    return b""
  }
  let data = (self.read_at_fn)(offset, length)
  self.verify_version()
  if data.length() != length {
    raise @base.CorruptFormat(
      part=self.source_id,
      reason="incomplete source read at offset \{offset}: expected \{length} bytes, got \{data.length()}",
    )
  }
  if self.bytes_read <= 0x7fffffff - length {
    self.bytes_read += length
  } else {
    self.bytes_read = 0x7fffffff
  }
  self.read_count += 1
  data
}

///|
fn check_span(
  data : BytesView,
  offset : Int32,
  length : Int32,
) -> BytesView raise @base.CoreError {
  if offset < 0 ||
    length < 0 ||
    offset > data.length() ||
    length > data.length() - offset {
    raise @base.CorruptFormat(
      part="zip",
      reason="truncated ZIP structure at offset \{offset}, length \{length}",
    )
  }
  data[offset:offset + length]
}

///|
fn read_u16_le(data : BytesView, offset : Int32) -> Int32 raise @base.CoreError {
  let bytes = check_span(data, offset, 2)
  bytes[0].to_int() | (bytes[1].to_int() << 8)
}

///|
fn read_u32_le(
  data : BytesView,
  offset : Int32,
) -> UInt32 raise @base.CoreError {
  let bytes = check_span(data, offset, 4)
  bytes[0].to_uint() |
  (bytes[1].to_uint() << 8) |
  (bytes[2].to_uint() << 16) |
  (bytes[3].to_uint() << 24)
}

///|
fn read_u64_le(
  data : BytesView,
  offset : Int32,
) -> UInt64 raise @base.CoreError {
  let bytes = check_span(data, offset, 8)
  let mut value = 0UL
  for i in 0..<8 {
    value = value | (bytes[i].to_uint64() << (i * 8))
  }
  value
}

///|
fn u64_to_nonneg_int(
  value : UInt64,
  label : String,
) -> Int32 raise @base.CoreError {
  if value > 0x7fffffffUL {
    raise @base.BudgetExceeded(
      kind="zip_int32_overflow:\{label}",
      actual=0x7fffffff,
      limit=0x7fffffff,
    )
  }
  value.to_int()
}

///|
fn push_u16_le(buf : Array[Byte], value : Int32) -> Unit {
  buf.push((value & 0xff).to_byte())
  buf.push(((value >> 8) & 0xff).to_byte())
}

///|
fn push_u32_le(buf : Array[Byte], value : UInt32) -> Unit {
  buf.push((value & 0xffU).to_byte())
  buf.push(((value >> 8) & 0xffU).to_byte())
  buf.push(((value >> 16) & 0xffU).to_byte())
  buf.push(((value >> 24) & 0xffU).to_byte())
}

///|
fn push_u64_le(buf : Array[Byte], value : UInt64) -> Unit {
  for i in 0..<8 {
    buf.push(((value >> (i * 8)) & 0xffUL).to_byte())
  }
}

///|
fn push_bytes(buf : Array[Byte], bytes : BytesView) -> Unit {
  for b in bytes {
    buf.push(b)
  }
}

///|
fn write_u32_le_at(buf : Array[Byte], offset : Int32, value : UInt32) -> Unit {
  buf[offset] = (value & 0xffU).to_byte()
  buf[offset + 1] = ((value >> 8) & 0xffU).to_byte()
  buf[offset + 2] = ((value >> 16) & 0xffU).to_byte()
  buf[offset + 3] = ((value >> 24) & 0xffU).to_byte()
}

///|
let crc32_table : FixedArray[UInt32] = {
  let table = FixedArray::make(256, 0U)
  for i in 0..<256 {
    let mut c = i.reinterpret_as_uint()
    for _ in 0..<8 {
      c = if (c & 1U) != 0U { 0xedb88320U ^ (c >> 1) } else { c >> 1 }
    }
    table[i] = c
  }
  table
}

///|
/// Compute standard IEEE 802.3 CRC-32 over `data`.
fn crc32(data : BytesView) -> UInt32 {
  let mut c = 0xffffffffU
  for b in data {
    let idx = ((c ^ b.to_uint()) & 0xffU).reinterpret_as_int()
    c = crc32_table[idx] ^ (c >> 8)
  }
  c ^ 0xffffffffU
}

///|
const FNV128A_HEX_DIGITS : String = "0123456789abcdef"

///|
priv struct Fnv128a {
  mut hi : UInt64
  mut lo : UInt64
}

///|
fn Fnv128a::new() -> Fnv128a {
  Fnv128a::{ hi: 0x6c62272e07bb0142UL, lo: 0x62b821756295c58dUL, }
}

///|
fn Fnv128a::write_byte(self : Fnv128a, b : Byte) -> Unit {
  let lo_xor = self.lo ^ b.to_uint64()
  let lo0 = lo_xor & 0xffffffffUL
  let lo1 = lo_xor >> 32
  let p0 = lo0 * 0x13bUL
  let p1 = lo1 * 0x13bUL + (p0 >> 32)
  self.lo = (p1 << 32) | (p0 & 0xffffffffUL)
  self.hi = self.hi * 0x13bUL + (p1 >> 32) + (lo_xor << 24)
}

///|
fn Fnv128a::write_bool(self : Fnv128a, v : Bool) -> Unit {
  self.write_byte(if v { 1 } else { 0 })
}

///|
fn Fnv128a::write_u32_le(self : Fnv128a, value : UInt32) -> Unit {
  self.write_byte((value & 0xffU).to_byte())
  self.write_byte(((value >> 8) & 0xffU).to_byte())
  self.write_byte(((value >> 16) & 0xffU).to_byte())
  self.write_byte(((value >> 24) & 0xffU).to_byte())
}

///|
fn Fnv128a::write_i32_le(self : Fnv128a, value : Int32) -> Unit {
  self.write_u32_le(value.reinterpret_as_uint())
}

///|
fn Fnv128a::write_bytes(self : Fnv128a, bytes : BytesView) -> Unit {
  for b in bytes {
    self.write_byte(b)
  }
}

///|
fn Fnv128a::write_len_bytes(self : Fnv128a, bytes : BytesView) -> Unit {
  self.write_i32_le(bytes.length())
  self.write_bytes(bytes)
}

///|
fn write_u64_hex_be(out : StringBuilder, value : UInt64) -> Unit {
  for i in 0..<16 {
    let shift = (15 - i) * 4
    let nibble = ((value >> shift) & 0xfUL).to_int()
    out.write_char(FNV128A_HEX_DIGITS[nibble].to_int().to_char().unwrap())
  }
}

///|
fn Fnv128a::to_hex(self : Fnv128a) -> String {
  let out = StringBuilder()
  write_u64_hex_be(out, self.hi)
  write_u64_hex_be(out, self.lo)
  out.to_string()
}
