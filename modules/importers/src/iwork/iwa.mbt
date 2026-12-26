///|
const MaxProtoDepth : Int32 = 32

///|
const MaxProtoFields : Int32 = 4096

///|
const MaxIwaRefDepth : Int32 = 24

///|
priv enum ProtoVal {
  Varint(UInt64)
  Fixed64(UInt64)
  BytesVal(Bytes)
  Fixed32
}

///|
priv struct ProtoField {
  number : Int32
  value : ProtoVal
}

///|
priv struct IwaObject {
  id : UInt64
  msg_type : Int32
  payload : Bytes
}

///|
fn read_proto_varint(
  data : BytesView,
  pos : Ref[Int32],
  part : String,
) -> UInt64 raise @failure.Failure {
  let mut result = 0UL
  let mut shift = 0
  let mut p = pos.val
  for _ in 0..<10 {
    guard p < data.length() else {
      @failure.reject("malformed-package", "Truncated protobuf varint", part~)
    }
    let b = data[p].to_uint64()
    p += 1
    if shift == 63 && b > 1UL {
      @failure.reject("malformed-package", "Overflowing protobuf varint", part~)
    }
    result = result | ((b & 0x7FUL) << shift)
    if (b & 0x80UL) == 0UL {
      pos.val = p
      return result
    }
    shift += 7
  }
  @failure.reject("malformed-package", "Protobuf varint too long", part~)
}

///|
fn parse_proto_fields(
  data : BytesView,
  depth : Int32,
  budget : @common.ImportBudget,
  part : String,
) -> Array[ProtoField] raise @failure.Failure {
  guard depth <= MaxProtoDepth else {
    @failure.reject(
      "limit-exceeded",
      "Protobuf nesting depth limit exceeded",
      part~,
    )
  }
  let fields : Array[ProtoField] = []
  let pos : Ref[Int32] = { val: 0, }
  while pos.val < data.length() {
    budget.charge_steps(1, part~)
    guard fields.length() < MaxProtoFields else {
      @failure.reject(
        "limit-exceeded",
        "Protobuf field count exceeded limit",
        part~,
      )
    }
    let tag = read_proto_varint(data, pos, part)
    let wire = (tag & 0x07UL).to_int()
    let num_u = tag >> 3
    guard num_u > 0UL && num_u <= 536_870_911UL else {
      @failure.reject(
        "malformed-package",
        "Invalid protobuf field number",
        part~,
      )
    }
    let number = num_u.to_int()
    match wire {
      0 => {
        let v = read_proto_varint(data, pos, part)
        fields.push({ number, value: Varint(v), })
      }
      1 => {
        guard pos.val + 8 <= data.length() else {
          @failure.reject(
            "malformed-package",
            "Truncated protobuf fixed64",
            part~,
          )
        }
        let p = pos.val
        let v = data[p].to_uint64() |
          (data[p + 1].to_uint64() << 8) |
          (data[p + 2].to_uint64() << 16) |
          (data[p + 3].to_uint64() << 24) |
          (data[p + 4].to_uint64() << 32) |
          (data[p + 5].to_uint64() << 40) |
          (data[p + 6].to_uint64() << 48) |
          (data[p + 7].to_uint64() << 56)
        pos.val = p + 8
        fields.push({ number, value: Fixed64(v), })
      }
      2 => {
        let len_u = read_proto_varint(data, pos, part)
        guard len_u <= (data.length() - pos.val).to_uint64() else {
          @failure.reject(
            "malformed-package",
            "Protobuf length-delimited field exceeds message bounds",
            part~,
          )
        }
        let flen = len_u.to_int()
        let p = pos.val
        let slice = data[p:p + flen].to_owned()
        pos.val = p + flen
        fields.push({ number, value: BytesVal(slice), })
      }
      5 => {
        guard pos.val + 4 <= data.length() else {
          @failure.reject(
            "malformed-package",
            "Truncated protobuf fixed32",
            part~,
          )
        }
        let p = pos.val
        pos.val = p + 4
        fields.push({ number, value: Fixed32, })
      }
      _ =>
        @failure.reject(
          "malformed-package",
          "Unsupported protobuf wire type \{wire}",
          part~,
        )
    }
  }
  fields
}

///|
fn proto_first_varint(fields : Array[ProtoField], num : Int32) -> UInt64? {
  for f in fields {
    if f.number == num && f.value is Varint(v) {
      return Some(v)
    }
  }
  None
}

///|
fn proto_first_bytes(fields : Array[ProtoField], num : Int32) -> Bytes? {
  for f in fields {
    if f.number == num && f.value is BytesVal(b) {
      return Some(b)
    }
  }
  None
}

///|
fn proto_all_bytes(fields : Array[ProtoField], num : Int32) -> Array[Bytes] {
  let out : Array[Bytes] = []
  for f in fields {
    if f.number == num && f.value is BytesVal(b) {
      out.push(b)
    }
  }
  out
}

///|
fn proto_all_strings(fields : Array[ProtoField], num : Int32) -> Array[String] {
  let out : Array[String] = []
  for b in proto_all_bytes(fields, num) {
    let (s, _) = @common.decode_charset(b, "utf-8")
    out.push(s)
  }
  out
}

///|
fn proto_first_string(fields : Array[ProtoField], num : Int32) -> String? {
  proto_first_bytes(fields, num).map(b => {
    let (s, _) = @common.decode_charset(b, "utf-8")
    s
  })
}

///|
fn proto_first_ref(
  fields : Array[ProtoField],
  num : Int32,
  depth : Int32,
  budget : @common.ImportBudget,
  part : String,
) -> UInt64? raise @failure.Failure {
  guard proto_first_bytes(fields, num) is Some(b) else { return None }
  let sub = parse_proto_fields(b[:], depth + 1, budget, part)
  proto_first_varint(sub, 1)
}

///|
fn proto_all_refs(
  fields : Array[ProtoField],
  num : Int32,
  depth : Int32,
  budget : @common.ImportBudget,
  part : String,
) -> Array[UInt64] raise @failure.Failure {
  let out : Array[UInt64] = []
  for b in proto_all_bytes(fields, num) {
    let sub = parse_proto_fields(b[:], depth + 1, budget, part)
    if proto_first_varint(sub, 1) is Some(id) {
      out.push(id)
    }
  }
  out
}

///|
/// Decompresses all IWA Snappy frames in a single `.iwa` stream and parses
/// `(ArchiveInfo, message payload)` records into `objects`.
fn parse_iwa_stream(
  raw : Bytes,
  budget : @common.ImportBudget,
  part : String,
  objects : Map[UInt64, IwaObject],
  order : Array[UInt64],
) -> Unit raise @failure.Failure {
  let decompressed = Buffer(capacity=raw.length())
  let mut pos = 0
  while pos < raw.length() {
    budget.charge_steps(1, part~)
    guard pos + 4 <= raw.length() else {
      @failure.reject("malformed-package", "Truncated IWA chunk header", part~)
    }
    let chunk_type = raw[pos].to_int()
    guard chunk_type == 0x00 else {
      @failure.reject(
        "malformed-package",
        "Unsupported IWA chunk type \{chunk_type}",
        part~,
      )
    }
    let chunk_len = raw[pos + 1].to_int() |
      (raw[pos + 2].to_int() << 8) |
      (raw[pos + 3].to_int() << 16)
    pos += 4
    guard chunk_len > 0 && pos + chunk_len <= raw.length() else {
      @failure.reject("malformed-package", "Truncated IWA Snappy chunk", part~)
    }
    let chunk = snappy_decompress(raw[pos:pos + chunk_len], budget, part)
    pos += chunk_len
    decompressed.write_bytesview(chunk[:])
  }
  let stream = decompressed.to_bytes()
  let sview = stream[:]
  let sp : Ref[Int32] = { val: 0, }
  while sp.val < sview.length() {
    budget.charge_steps(1, part~)
    let hdr_len_u = read_proto_varint(sview, sp, part)
    guard hdr_len_u <= (sview.length() - sp.val).to_uint64() else {
      @failure.reject(
        "malformed-package",
        "IWA ArchiveInfo length exceeds stream bounds",
        part~,
      )
    }
    let hdr_len = hdr_len_u.to_int()
    let hdr_bytes = sview[sp.val:sp.val + hdr_len]
    sp.val += hdr_len
    let info_fields = parse_proto_fields(hdr_bytes, 0, budget, part)
    let obj_id = proto_first_varint(info_fields, 1).unwrap_or(0UL)
    let msg_infos = proto_all_bytes(info_fields, 2)
    for mi_bytes in msg_infos {
      let mi_fields = parse_proto_fields(mi_bytes[:], 1, budget, part)
      let msg_type = proto_first_varint(mi_fields, 1).unwrap_or(0UL).to_int()
      let msg_len_u = proto_first_varint(mi_fields, 3).unwrap_or(0UL)
      guard msg_len_u <= (sview.length() - sp.val).to_uint64() else {
        @failure.reject(
          "malformed-package",
          "IWA message payload length exceeds stream bounds",
          part~,
        )
      }
      let msg_len = msg_len_u.to_int()
      let payload = sview[sp.val:sp.val + msg_len].to_owned()
      sp.val += msg_len
      if obj_id != 0UL {
        budget.charge_objects(1, part~)
        if objects.contains(obj_id) {
          @failure.reject(
            "malformed-package",
            "Duplicate IWA object identifier \{obj_id}",
            part~,
          )
        }
        objects[obj_id] = { id: obj_id, msg_type, payload, }
        order.push(obj_id)
      }
    }
  }
}

///|
/// Verifies object reference reachability has no cycles and respects depth limits.
fn validate_ref_graph(
  root_id : UInt64,
  objects : Map[UInt64, IwaObject],
  visiting : Set[UInt64],
  visited : Set[UInt64],
  depth : Int32,
  kind : String,
  budget : @common.ImportBudget,
) -> Unit raise @failure.Failure {
  if visited.contains(root_id) {
    return
  }
  guard !visiting.contains(root_id) else {
    @failure.reject(
      "malformed-package",
      "Cyclic object reference detected in IWA archive (object \{root_id})",
    )
  }
  guard depth <= MaxIwaRefDepth else {
    @failure.reject(
      "limit-exceeded", "IWA object reference nesting depth exceeded",
    )
  }
  guard objects.get(root_id) is Some(obj) else { return }
  visiting.insert(root_id)
  let fields = parse_proto_fields(obj.payload[:], 0, budget, "iwa-ref")
  // Check exact TSP.Reference container fields per archive type and iWork kind.
  let ref_field_nums : Array[Int32] = match (kind, obj.msg_type) {
    ("pages", 10000) => [1, 2, 3, 4]
    ("pages", 10011) => [1, 2, 3]
    ("numbers", 1) => [1, 2, 3, 4, 5]
    ("numbers", 2) => [2]
    ("numbers", 6000) => [2]
    ("keynote", 1) | ("key", 1) => [1, 2, 3, 4, 5]
    ("keynote", 2) | ("key", 2) => [1]
    ("keynote", 4) | ("key", 4) => [1, 2]
    ("keynote", 5) | ("key", 5) => [2, 3, 4]
    (_, 2011) => [2]
    _ => []
  }
  for fnum in ref_field_nums {
    for target in proto_all_refs(fields, fnum, 1, budget, "iwa-ref") {
      if target != 0UL && objects.contains(target) {
        validate_ref_graph(
          target,
          objects,
          visiting,
          visited,
          depth + 1,
          kind,
          budget,
        )
      }
    }
  }
  visiting.remove(root_id)
  visited.insert(root_id)
}
