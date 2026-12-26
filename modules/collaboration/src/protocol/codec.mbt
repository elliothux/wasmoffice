///|
/// WOCB v1 binary frame codec for P46 collaboration transport.
///
/// Header layout (16 bytes fixed):
///   [0..4)   ASCII "WOCB" (0x57, 0x4F, 0x43, 0x42)
///   [4]      majorVersion = 1 (u8)
///   [5]      msgType (u8: 1..=9)
///   [6..8)   flags (u16 LE; bits 0..7 required, bits 8..15 optional)
///   [8..12)  headerLen (u32 LE)
///   [12..16) bodyLen (u32 LE)
///
/// Header payload (headerLen bytes):
///   - When (flags & 0x0100) == 0: bare UTF-8 canonical JSON object bytes.
///   - When (flags & 0x0100) != 0:
///       [metaJsonLen: u32 LE][metaJsonBytes][extCount: u16 LE]
///       followed by extCount TLV entries: [tag: u16 LE][len: u32 LE][bytes: len]
///
/// Total frame byte length MUST equal 16 + headerLen + bodyLen.

///|
pub const FrameHeaderSize : Int32 = 16

///|
pub const FrameMajorVersion : Byte = b'\x01'

///|
pub const FlagRequiredMask : UInt16 = 0x00FF

///|
pub const FlagOptionalMask : UInt16 = 0xFF00

///|
pub const FlagKnownRequiredMask : UInt16 = 0x0000

///|
pub const FlagHasExtensions : UInt16 = 0x0100

///|
pub const DefaultMaxFrameBytes : Int32 = 1_048_576

///|
pub const DefaultMaxPresenceFrameBytes : Int32 = 4_096

///|
pub const DefaultMaxBatchSteps : Int32 = 256

///|
pub const DefaultMaxPendingBatches : Int32 = 128

///|
pub const DefaultMaxPendingBytes : Int32 = 8_388_608

///|
pub const DefaultGapWaitMs : Int32 = 10_000

///|
pub const DefaultMaxDecodedNodes : Int32 = 65_536

///|
pub const DefaultMaxNestingDepth : Int32 = 64

///|
pub const DefaultMaxAttachmentBytes : Int64 = 16_777_216L

///|
let max_u64_decimal_str : String = "18446744073709551615"

///|
/// Stable collaboration error codes shared across MoonBit, TS, and server.
#derive(Eq, Debug)
pub(all) enum CollabErrorCode {
  WrongGeneration
  MissingDependency
  Forbidden
  LimitExceeded
  Conflict
  StorageUnavailable
  Unsupported
}

///|
pub fn CollabErrorCode::as_str(self : CollabErrorCode) -> String {
  match self {
    WrongGeneration => "wrong-generation"
    MissingDependency => "missing-dependency"
    Forbidden => "forbidden"
    LimitExceeded => "limit-exceeded"
    Conflict => "conflict"
    StorageUnavailable => "storage-unavailable"
    Unsupported => "unsupported"
  }
}

///|
pub fn CollabErrorCode::from_str(s : String) -> CollabErrorCode? {
  match s {
    "wrong-generation" => Some(WrongGeneration)
    "missing-dependency" => Some(MissingDependency)
    "forbidden" => Some(Forbidden)
    "limit-exceeded" => Some(LimitExceeded)
    "conflict" => Some(Conflict)
    "storage-unavailable" => Some(StorageUnavailable)
    "unsupported" => Some(Unsupported)
    _ => None
  }
}

///|
/// Error raised when decoding or encoding a WOCB frame fails validation.
#derive(Debug)
pub(all) suberror FrameError {
  FrameError(code~ : CollabErrorCode, message~ : String)
}

///|
/// Message types defined in WOCB v1.
#derive(Eq, Debug)
pub(all) enum FrameMsgType {
  Hello
  Welcome
  Sync
  Tx
  Ack
  Gap
  Reject
  Presence
  Chunk
}

///|
pub fn FrameMsgType::to_byte(self : FrameMsgType) -> Byte {
  match self {
    Hello => b'\x01'
    Welcome => b'\x02'
    Sync => b'\x03'
    Tx => b'\x04'
    Ack => b'\x05'
    Gap => b'\x06'
    Reject => b'\x07'
    Presence => b'\x08'
    Chunk => b'\x09'
  }
}

///|
pub fn FrameMsgType::from_byte(b : Byte) -> FrameMsgType? {
  match b {
    b'\x01' => Some(Hello)
    b'\x02' => Some(Welcome)
    b'\x03' => Some(Sync)
    b'\x04' => Some(Tx)
    b'\x05' => Some(Ack)
    b'\x06' => Some(Gap)
    b'\x07' => Some(Reject)
    b'\x08' => Some(Presence)
    b'\x09' => Some(Chunk)
    _ => None
  }
}

///|
/// Optional TLV extension attached to a frame header when `FlagHasExtensions` is set.
#derive(Eq, Debug)
pub(all) struct FrameExtension {
  tag : UInt16
  payload : Bytes
}

///|
/// Decoded WOCB v1 binary frame.
pub(all) struct Frame {
  msg_type : FrameMsgType
  flags : UInt16
  meta : Json
  meta_json_bytes : Bytes
  extensions : Array[FrameExtension]
  body : Bytes
}

///|
/// Resource budget configuration enforced by the codec and CRDT core.
#derive(Eq, Debug)
pub(all) struct BudgetConfig {
  max_frame_bytes : Int32
  max_presence_frame_bytes : Int32
  max_batch_steps : Int32
  max_pending_batches : Int32
  max_pending_bytes : Int32
  gap_wait_ms : Int32
  max_decoded_nodes : Int32
  max_nesting_depth : Int32
  max_attachment_bytes : Int64
}

///|
pub fn BudgetConfig::default() -> BudgetConfig {
  {
    max_frame_bytes: DefaultMaxFrameBytes,
    max_presence_frame_bytes: DefaultMaxPresenceFrameBytes,
    max_batch_steps: DefaultMaxBatchSteps,
    max_pending_batches: DefaultMaxPendingBatches,
    max_pending_bytes: DefaultMaxPendingBytes,
    gap_wait_ms: DefaultGapWaitMs,
    max_decoded_nodes: DefaultMaxDecodedNodes,
    max_nesting_depth: DefaultMaxNestingDepth,
    max_attachment_bytes: DefaultMaxAttachmentBytes,
  }
}

///|
/// Returns true iff `s` is a canonical unsigned 64-bit decimal string:
/// `"0"` or `[1-9][0-9]*` <= `18446744073709551615`.
pub fn is_canonical_u64_decimal(s : String) -> Bool {
  let n = s.length()
  if n == 0 || n > 20 {
    return false
  }
  if n > 1 && s.code_unit_at(0) == 48 {
    return false
  }
  for i in 0..<n {
    let cu = s.code_unit_at(i).to_int()
    if cu < 48 || cu > 57 {
      return false
    }
  }
  n < 20 || s <= max_u64_decimal_str
}

///|
/// Parses a canonical unsigned 64-bit decimal string without precision loss.
pub fn parse_u64_decimal(s : String) -> UInt64 raise FrameError {
  guard is_canonical_u64_decimal(s) else {
    raise FrameError(
      code=Unsupported,
      message="Expected canonical u64 decimal string",
    )
  }
  let mut acc : UInt64 = 0UL
  for i in 0..<s.length() {
    let digit = (s.code_unit_at(i).to_int() - 48).to_uint64()
    acc = acc * 10UL + digit
  }
  acc
}

///|
/// Formats an unsigned 64-bit integer as a canonical decimal string.
pub fn format_u64_decimal(v : UInt64) -> String {
  v.to_string()
}

///|
/// Reads a required canonical u64 decimal string field from a metadata JSON object.
pub fn require_meta_u64(meta : Json, key : String) -> UInt64 raise FrameError {
  match meta {
    Object(map) =>
      match map.get(key) {
        Some(String(raw)) => parse_u64_decimal(raw)
        _ =>
          raise FrameError(
            code=Unsupported,
            message="Metadata field '\{key}' must be a canonical u64 decimal string",
          )
      }
    _ =>
      raise FrameError(
        code=Unsupported,
        message="Frame metadata must be a JSON object",
      )
  }
}

///|
fn write_u16_le(buf : Array[Byte], v : UInt16) -> Unit {
  let n = v.to_int()
  buf.push((n & 0xFF).to_byte())
  buf.push(((n >> 8) & 0xFF).to_byte())
}

///|
fn write_u32_le(buf : Array[Byte], v : UInt32) -> Unit {
  buf.push((v & 0xFFU).to_byte())
  buf.push(((v >> 8) & 0xFFU).to_byte())
  buf.push(((v >> 16) & 0xFFU).to_byte())
  buf.push(((v >> 24) & 0xFFU).to_byte())
}

///|
fn read_u16_le(bytes : Bytes, offset : Int32) -> UInt16 {
  let b0 = bytes[offset].to_int()
  let b1 = bytes[offset + 1].to_int()
  (b0 | (b1 << 8)).to_uint16()
}

///|
fn read_u32_le(bytes : Bytes, offset : Int32) -> UInt32 {
  let b0 = bytes[offset].to_uint()
  let b1 = bytes[offset + 1].to_uint()
  let b2 = bytes[offset + 2].to_uint()
  let b3 = bytes[offset + 3].to_uint()
  b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
}

///|
fn slice_bytes(bytes : Bytes, start : Int32, len : Int32) -> Bytes {
  Bytes::from_iter(bytes[start:start + len].iter())
}

///|
fn compare_bytes_lex(a : Bytes, b : Bytes) -> Int32 {
  let la = a.length()
  let lb = b.length()
  let n = if la < lb { la } else { lb }
  for i in 0..<n {
    let ba = a[i].to_int()
    let bb = b[i].to_int()
    if ba < bb {
      return -1
    }
    if ba > bb {
      return 1
    }
  }
  if la < lb {
    -1
  } else if la > lb {
    1
  } else {
    0
  }
}

///|
fn write_json_string_escaped(sb : StringBuilder, s : String) -> Unit {
  sb.write_char('"')
  for i in 0..<s.length() {
    let cu = s.code_unit_at(i).to_int()
    match cu {
      34 => sb.write_string("\\\"")
      92 => sb.write_string("\\\\")
      8 => sb.write_string("\\b")
      12 => sb.write_string("\\f")
      10 => sb.write_string("\\n")
      13 => sb.write_string("\\r")
      9 => sb.write_string("\\t")
      c if c < 0x20 => {
        let hex = "0123456789abcdef"
        sb.write_string("\\u00")
        sb.write_char(hex[(c >> 4) & 0x0F].to_int().unsafe_to_char())
        sb.write_char(hex[c & 0x0F].to_int().unsafe_to_char())
      }
      _ => sb.write_string(s[i:i + 1].to_owned())
    }
  }
  sb.write_char('"')
}

///|
fn write_canonical_json(
  sb : StringBuilder,
  value : Json,
  depth : Int32,
  max_depth : Int32,
) -> Unit raise FrameError {
  guard depth <= max_depth else {
    raise FrameError(
      code=LimitExceeded,
      message="Metadata JSON exceeds max nesting depth",
    )
  }
  match value {
    Null => sb.write_string("null")
    True => sb.write_string("true")
    False => sb.write_string("false")
    Number(num, repr~) => {
      guard !num.is_nan() && !num.is_inf() else {
        raise FrameError(
          code=Unsupported,
          message="Non-finite JSON number is not allowed in frame metadata",
        )
      }
      match repr {
        Some(raw) => sb.write_string(raw)
        None =>
          if num == num.to_int64().to_double() &&
            num >= -9007199254740991.0 &&
            num <= 9007199254740991.0 {
            if num == 0.0 {
              sb.write_string("0")
            } else {
              sb.write_string(num.to_int64().to_string())
            }
          } else {
            sb.write_string(num.to_string())
          }
      }
    }
    String(s) => write_json_string_escaped(sb, s)
    Array(items) => {
      sb.write_char('[')
      for i in 0..<items.length() {
        if i > 0 {
          sb.write_char(',')
        }
        write_canonical_json(sb, items[i], depth + 1, max_depth)
      }
      sb.write_char(']')
    }
    Object(map) => {
      let keys : Array[(String, Bytes)] = []
      for k, _ in map {
        keys.push((k, @utf8.encode(k)))
      }
      keys.sort_by((a, b) => compare_bytes_lex(a.1, b.1))
      sb.write_char('{')
      for i in 0..<keys.length() {
        if i > 0 {
          sb.write_char(',')
        }
        let k = keys[i].0
        write_json_string_escaped(sb, k)
        sb.write_char(':')
        match map.get(k) {
          Some(v) => write_canonical_json(sb, v, depth + 1, max_depth)
          None => sb.write_string("null")
        }
      }
      sb.write_char('}')
    }
  }
}

///|
/// Encodes a JSON value into canonical UTF-8 bytes (sorted keys, no extra whitespace).
pub fn encode_canonical_json(
  value : Json,
  max_depth~ : Int32 = DefaultMaxNestingDepth,
) -> Bytes raise FrameError {
  let sb = StringBuilder()
  write_canonical_json(sb, value, 0, max_depth)
  @utf8.encode(sb.to_string())
}

///|
fn check_json_depth(
  value : Json,
  depth : Int32,
  max_depth : Int32,
  nodes : Ref[Int32],
  max_nodes : Int32,
) -> Unit raise FrameError {
  nodes.val = nodes.val + 1
  guard nodes.val <= max_nodes else {
    raise FrameError(
      code=LimitExceeded,
      message="Metadata JSON exceeds max decoded nodes",
    )
  }
  guard depth <= max_depth else {
    raise FrameError(
      code=LimitExceeded,
      message="Metadata JSON exceeds max nesting depth",
    )
  }
  match value {
    Array(items) =>
      for item in items {
        check_json_depth(item, depth + 1, max_depth, nodes, max_nodes)
      }
    Object(map) =>
      for _, v in map {
        check_json_depth(v, depth + 1, max_depth, nodes, max_nodes)
      }
    _ => ()
  }
}

///|
fn parse_meta_json_bytes(
  raw : Bytes,
  budget : BudgetConfig,
) -> Json raise FrameError {
  guard raw.length() >= 2 && raw[0] == b'{' && raw[raw.length() - 1] == b'}' else {
    raise FrameError(
      code=Unsupported,
      message="Frame metadata must be a bare UTF-8 JSON object",
    )
  }
  let text = @utf8.decode(raw) catch {
    _ =>
      raise FrameError(
        code=Unsupported,
        message="Frame metadata is not valid UTF-8",
      )
  }
  let parsed = @json.parse(text) catch {
    _ =>
      raise FrameError(
        code=Unsupported,
        message="Frame metadata is not valid JSON",
      )
  }
  guard parsed is Object(_) else {
    raise FrameError(
      code=Unsupported,
      message="Frame metadata must be a JSON object",
    )
  }
  let nodes = Ref(0)
  check_json_depth(
    parsed,
    0,
    budget.max_nesting_depth,
    nodes,
    budget.max_decoded_nodes,
  )
  parsed
}

///|
fn effective_frame_limit(
  msg_type : FrameMsgType,
  budget : BudgetConfig,
) -> Int32 {
  if msg_type == Presence &&
    budget.max_presence_frame_bytes < budget.max_frame_bytes {
    budget.max_presence_frame_bytes
  } else {
    budget.max_frame_bytes
  }
}

///|
fn check_required_flags(flags : UInt16) -> Unit raise FrameError {
  let req = flags & FlagRequiredMask
  let unknown = req & (FlagKnownRequiredMask ^ FlagRequiredMask)
  guard unknown == 0 else {
    raise FrameError(
      code=Unsupported,
      message="Unknown required frame flag bits",
    )
  }
}

///|
/// Encodes a WOCB v1 binary frame.
pub fn encode_frame(
  msg_type : FrameMsgType,
  meta : Json,
  body : Bytes,
  flags~ : UInt16 = 0,
  extensions~ : Array[FrameExtension] = [],
  budget~ : BudgetConfig = BudgetConfig::default(),
) -> Bytes raise FrameError {
  guard meta is Object(_) else {
    raise FrameError(
      code=Unsupported,
      message="Frame metadata must be a JSON object",
    )
  }
  check_required_flags(flags)
  let effective_flags = if !extensions.is_empty() {
    flags | FlagHasExtensions
  } else {
    flags
  }
  let meta_bytes = encode_canonical_json(
    meta,
    max_depth=budget.max_nesting_depth,
  )
  let header_payload : Array[Byte] = []
  if (effective_flags & FlagHasExtensions) == 0 {
    for i in 0..<meta_bytes.length() {
      header_payload.push(meta_bytes[i])
    }
  } else {
    guard extensions.length() <= 65535 else {
      raise FrameError(
        code=LimitExceeded,
        message="Frame extension count exceeds u16 maximum",
      )
    }
    write_u32_le(header_payload, meta_bytes.length().reinterpret_as_uint())
    for i in 0..<meta_bytes.length() {
      header_payload.push(meta_bytes[i])
    }
    write_u16_le(header_payload, extensions.length().to_uint16())
    for ext in extensions {
      write_u16_le(header_payload, ext.tag)
      write_u32_le(header_payload, ext.payload.length().reinterpret_as_uint())
      for i in 0..<ext.payload.length() {
        header_payload.push(ext.payload[i])
      }
    }
  }
  let header_len = header_payload.length().to_int64()
  let body_len = body.length().to_int64()
  let max_bytes = effective_frame_limit(msg_type, budget).to_int64()
  let total_len = FrameHeaderSize.to_int64() + header_len + body_len
  guard total_len <= max_bytes else {
    raise FrameError(
      code=LimitExceeded,
      message="Encoded frame exceeds maximum frame size",
    )
  }
  let out : Array[Byte] = Array(capacity=total_len.to_int())
  // Magic "WOCB"
  out.push(b'\x57')
  out.push(b'\x4F')
  out.push(b'\x43')
  out.push(b'\x42')
  out.push(FrameMajorVersion)
  out.push(msg_type.to_byte())
  write_u16_le(out, effective_flags)
  write_u32_le(out, header_payload.length().reinterpret_as_uint())
  write_u32_le(out, body.length().reinterpret_as_uint())
  for b in header_payload {
    out.push(b)
  }
  for i in 0..<body.length() {
    out.push(body[i])
  }
  Bytes::from_array(out)
}

///|
/// Decodes and validates a WOCB v1 binary frame with overflow-safe bounds checks.
pub fn decode_frame(
  raw : Bytes,
  budget~ : BudgetConfig = BudgetConfig::default(),
) -> Frame raise FrameError {
  let raw_len = raw.length().to_int64()
  guard raw_len >= FrameHeaderSize.to_int64() else {
    raise FrameError(
      code=Unsupported,
      message="Frame truncated: shorter than 16-byte header",
    )
  }
  guard raw[0] == b'\x57' &&
    raw[1] == b'\x4F' &&
    raw[2] == b'\x43' &&
    raw[3] == b'\x42' else {
    raise FrameError(code=Unsupported, message="Invalid WOCB frame magic")
  }
  guard raw[4] == FrameMajorVersion else {
    raise FrameError(code=Unsupported, message="Unsupported WOCB major version")
  }
  let msg_type = match FrameMsgType::from_byte(raw[5]) {
    Some(t) => t
    None =>
      raise FrameError(code=Unsupported, message="Unknown WOCB message type")
  }
  let flags = read_u16_le(raw, 6)
  check_required_flags(flags)
  let header_len_u64 = read_u32_le(raw, 8).to_uint64()
  let body_len_u64 = read_u32_le(raw, 12).to_uint64()
  let max_bytes_u64 = effective_frame_limit(msg_type, budget).to_uint64()
  let header_base_u64 = FrameHeaderSize.to_uint64()
  // Overflow-safe total length validation: compare against limit before adding.
  guard header_len_u64 <= max_bytes_u64 &&
    body_len_u64 <= max_bytes_u64 &&
    header_base_u64 <= max_bytes_u64 &&
    header_len_u64 <= max_bytes_u64 - header_base_u64 &&
    body_len_u64 <= max_bytes_u64 - header_base_u64 - header_len_u64 else {
    let raw_total_overflow = header_len_u64 > 0xFFFFFFFFUL - header_base_u64 ||
      body_len_u64 > 0xFFFFFFFFUL
    if raw_total_overflow {
      raise FrameError(
        code=LimitExceeded,
        message="Frame header/body length overflows frame bounds",
      )
    }
    let declared_total = header_base_u64 + header_len_u64 + body_len_u64
    if declared_total > max_bytes_u64 {
      raise FrameError(
        code=LimitExceeded,
        message="Frame exceeds maximum allowed byte size",
      )
    }
    raise FrameError(code=LimitExceeded, message="Frame length exceeds bounds")
  }
  let total_u64 = header_base_u64 + header_len_u64 + body_len_u64
  guard total_u64 == raw.length().to_uint64() else {
    raise FrameError(
      code=Unsupported,
      message="Frame length mismatch: truncated or trailing bytes",
    )
  }
  let header_start = FrameHeaderSize
  let header_len = header_len_u64.to_int()
  let header_end = header_start + header_len
  let body_len = body_len_u64.to_int()
  let extensions : Array[FrameExtension] = []
  let meta_json_bytes = if (flags & FlagHasExtensions) == 0 {
    slice_bytes(raw, header_start, header_len)
  } else {
    guard header_len >= 6 else {
      raise FrameError(
        code=Unsupported,
        message="Extended frame header shorter than 6 bytes",
      )
    }
    let meta_len_u64 = read_u32_le(raw, header_start).to_uint64()
    let avail_after_meta_len = (header_len - 4).to_uint64()
    guard meta_len_u64 <= avail_after_meta_len &&
      avail_after_meta_len - meta_len_u64 >= 2UL else {
      raise FrameError(
        code=Unsupported,
        message="Extended frame metaJsonLen exceeds header bounds",
      )
    }
    let meta_len = meta_len_u64.to_int()
    let meta_bytes = slice_bytes(raw, header_start + 4, meta_len)
    let ext_count_offset = header_start + 4 + meta_len
    let ext_count = read_u16_le(raw, ext_count_offset).to_int()
    let mut pos = ext_count_offset + 2
    for _ in 0..<ext_count {
      let remaining = (header_end - pos).to_uint64()
      guard remaining >= 6UL else {
        raise FrameError(
          code=Unsupported,
          message="Truncated TLV extension header",
        )
      }
      let tag = read_u16_le(raw, pos)
      let ext_len_u64 = read_u32_le(raw, pos + 2).to_uint64()
      let payload_avail = remaining - 6UL
      guard ext_len_u64 <= payload_avail else {
        raise FrameError(
          code=Unsupported,
          message="TLV extension length exceeds header bounds",
        )
      }
      let ext_len = ext_len_u64.to_int()
      let payload = slice_bytes(raw, pos + 6, ext_len)
      extensions.push({ tag, payload, })
      pos = pos + 6 + ext_len
    }
    guard pos == header_end else {
      raise FrameError(
        code=Unsupported,
        message="Trailing bytes after TLV extensions in frame header",
      )
    }
    meta_bytes
  }
  let meta = parse_meta_json_bytes(meta_json_bytes, budget)
  let body = slice_bytes(raw, header_end, body_len)
  { msg_type, flags, meta, meta_json_bytes, extensions, body, }
}
