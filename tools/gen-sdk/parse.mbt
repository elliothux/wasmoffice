///|
struct FieldSpec {
  name : String
  ty : String
}

///|
struct StructSpec {
  name : String
  fields : Array[FieldSpec]
  alias_target : String?
}

///|
struct AttachmentRow {
  field : String
  limit : String
}

///|
struct OpRow {
  operation : String
  mut wire_operation : String
  request_type : String
  result_type : String
  mut visibility : String
  mut access : String
  mut revision : String
  mut batchable : Bool
  mut attachments : Array[AttachmentRow]
  mut decode : String
}

///|
fn trim(s : String) -> String {
  s.trim().to_owned()
}

///|
fn pair_inner(s : String, p : String, q : String) -> String? {
  match s.strip_prefix(p) {
    Some(r) => r.strip_suffix(q).map(v => v.to_owned())
    None => None
  }
}

///|
fn split_top_level(s : String, sep : Char) -> Array[String] {
  let out : Array[String] = []
  let sep_code = sep.to_int()
  let mut dp = 0
  let mut db = 0
  let mut dc = 0
  let mut start = 0
  let mut in_str = false
  let mut esc = false
  for i in 0..<s.length() {
    let cu = s.code_unit_at(i).to_int()
    if in_str {
      if esc {
        esc = false
      } else if cu == 92 {
        esc = true
      } else if cu == 34 {
        in_str = false
      }
      continue
    }
    match cu {
      34 => in_str = true
      40 => dp += 1
      41 => dp -= 1
      91 => db += 1
      93 => db -= 1
      123 => dc += 1
      125 => dc -= 1
      _ if cu == sep_code && dp == 0 && db == 0 && dc == 0 => {
        out.push(s[start:i].trim().to_owned())
        start = i + 1
      }
      _ => ()
    }
  }
  let tail = s[start:].trim().to_owned()
  if tail != "" {
    out.push(tail)
  }
  out
}

///|
fn unquote(s : String) -> String raise {
  let t = trim(s)
  guard pair_inner(t, "\"", "\"") is Some(inner) else {
    fail("Bad string: \{t}")
  }
  inner
}

///|
fn split2(s : String, sep : String) -> (String, String)? {
  match s.find(sep) {
    Some(i) =>
      Some((trim(s[:i].to_owned()), trim(s[i + sep.length():].to_owned())))
    None => None
  }
}

///|
fn parse_type_alias(line : String) -> StructSpec? {
  if line.strip_prefix("pub using ") is Some(u) &&
    u.strip_suffix("}") is Some(r) &&
    split2(r.to_owned(), "{") is Some((pkg, body)) &&
    body.strip_prefix("type ") is Some(t) &&
    split2(t.to_owned(), " as ") is Some((src, alias_name)) {
    return Some({
      name: trim(alias_name),
      fields: [],
      alias_target: Some(
        if trim(pkg) == "" {
          trim(src)
        } else {
          "\{trim(pkg)}.\{trim(src)}"
        },
      ),
    })
  }
  let rest = match line.strip_prefix("pub type ") {
    Some(r) => Some(r)
    None => line.strip_prefix("pub(all) type ")
  }
  guard rest is Some(r) && split2(r.to_owned(), "=") is Some((n, tgt)) else {
    return None
  }
  Some({ name: trim(n), fields: [], alias_target: Some(trim(tgt)), })
}

///|
fn parse_struct_renames(
  content : String,
  out : Map[String, String],
) -> Unit raise {
  let mut pending = ""
  let mut collecting = false
  let mut derive_buf = StringBuilder()
  let mut depth = 0
  for lv in content.split("\n") {
    let line = lv.trim().to_owned()
    if !collecting && line.has_prefix("#derive(") {
      collecting = true
      derive_buf = StringBuilder()
      depth = 0
    }
    if collecting {
      derive_buf.write_string(line)
      for i in 0..<line.length() {
        let cu = line.code_unit_at(i).to_int()
        if cu == 40 {
          depth += 1
        } else if cu == 41 {
          depth -= 1
        }
      }
      if depth == 0 {
        collecting = false
        let full = derive_buf.to_string()
        if full.strip_prefix("#derive(") is Some(d) &&
          d.strip_suffix(")") is Some(inner) &&
          split2(inner.to_owned(), "(fields(") is Some((_, rest)) {
          let trimmed = rest
            .strip_suffix("))")
            .map(v => v.to_owned())
            .unwrap_or(rest)
          pending = trimmed
        }
      }
    } else if pair_inner(line, "pub(all) struct ", " {") is Some(name) &&
      pending != "" {
      for entry in split_top_level(pending, ',') {
        guard entry.strip_suffix(")") is Some(r) &&
          split2(r.to_owned(), "(") is Some((f, opts)) else {
          continue
        }
        for opt in split_top_level(opts, ',') {
          if trim(opt).strip_prefix("rename=") is Some(v) {
            out["\{trim(name)}.\{f}"] = unquote(v.to_owned())
          }
        }
      }
      pending = ""
    } else if line == "" || line == "///|" {
      pending = ""
    }
  }
}

///|
let num_types : Array[String] = [
  "Int", "Int32", "Double", "RequestInt", "RequestNumber", "Utf16Offset", "RequestInt64",
  "SceneSlot",
]

///|
fn map_mbt_type(
  raw : String,
  known_structs : Map[String, Bool],
  used_common : Map[String, Bool],
) -> (String, Bool) raise {
  let t = trim(raw)
  if t.strip_suffix("?") is Some(inner) {
    return (map_mbt_type(inner.to_owned(), known_structs, used_common).0, true)
  }
  for
    pair in [
      ("@common.RequiredNullable[", "RequiredNullable"),
      ("Array[", "Array"),
      ("Map[String, ", "Map"),
    ] {
    if pair_inner(t, pair.0, "]") is Some(inner) {
      let (ts, opt) = map_mbt_type(inner, known_structs, used_common)
      if pair.1 == "RequiredNullable" {
        return ("(\{ts} | null)", false)
      }
      let elem = if opt { "(\{ts} | undefined)" } else { ts }
      let wrapped = if pair.1 == "Array" {
        "readonly (\{elem})[]"
      } else {
        "Readonly<Record<string, \{elem}>>"
      }
      return (wrapped, false)
    }
  }
  let stripped = t.strip_prefix("@common.").map(v => v.to_owned()).unwrap_or(t)
  if num_types.contains(stripped) {
    return ("number", false)
  }
  match stripped {
    "String" | "DecimalOffset64" => ("string", false)
    "Bool" => ("boolean", false)
    "Int64" => ("number | string", false)
    "Unit" => ("undefined", false)
    "@json.Json" | "Json" => ("unknown", false)
    "AttachmentSlot" | "OutputSlot" => ("Uint8Array", false)
    "NullableAttachmentSlot" | "NullableOutputSlot" =>
      ("Uint8Array | null", false)
    "RequestProfile" => ("Readonly<Record<string, string>>", false)
    "PdfPageRef" => ("string | number", false)
    "ProtocolError" => ("ProtocolError", false)
    _ if known_structs.contains(t) => ("Protocol\{t}", false)
    _ if known_structs.contains("common:\{stripped}") => {
      used_common[stripped] = true
      ("Protocol\{stripped}", false)
    }
    _ => fail("Unsupported MoonBit protocol type in .mbti: \{t}")
  }
}

///|
fn parse_mbti_structs(content : String) -> Array[StructSpec] raise {
  let structs : Array[StructSpec] = []
  let lines = content.split("\n").map(v => v.trim().to_owned()).collect()
  let mut i = 0
  while i < lines.length() {
    if pair_inner(lines[i], "pub(all) struct ", " {") is Some(name_raw) {
      let name = trim(name_raw)
      let fields : Array[FieldSpec] = []
      i += 1
      while i < lines.length() && lines[i] != "}" {
        if lines[i] != "" {
          guard split2(lines[i], ":") is Some((n, ty)) else {
            fail("Bad field \{name}: \{lines[i]}")
          }
          fields.push({ name: n, ty, })
        }
        i += 1
      }
      structs.push({ name, fields, alias_target: None, })
    } else if parse_type_alias(lines[i]) is Some(spec) {
      structs.push(spec)
    }
    i += 1
  }
  structs
}

///|
fn is_pascal_ascii_ident(s : String) -> Bool {
  !s.is_empty() &&
  s.code_unit_at(0) >= 65 &&
  s.code_unit_at(0) <= 90 &&
  s.iter().all(c => c.is_ascii_alphabetic() || c.is_ascii_digit())
}

///|
fn parse_attachments(
  format : String,
  operation : String,
  raw : String,
) -> Array[AttachmentRow] raise {
  let allowed = [
    "rangeBytes", "fileBytes", "imageBytes", "importBytes", "rgbaBytes", "externalWorkbookBytes",
    "delimitedBytes", "mediaBytes", "entropyBytes", "pptxReplaceImageBytes", "imageOrMediaBytes",
    "mediaHeaderBytes",
  ]
  guard pair_inner(trim(raw), "[", "]") is Some(inner_raw) else {
    fail("Malformed attachments array in \{format}.\{operation}: \{raw}")
  }
  let inner = trim(inner_raw)
  let out : Array[AttachmentRow] = []
  if inner.is_empty() {
    return out
  }
  for item in split_top_level(inner, ',') {
    if item == "" {
      continue
    }
    guard pair_inner(item, "{", "}") is Some(body) else {
      fail("Malformed attachment object in \{format}.\{operation}: \{item}")
    }
    let mut field = ""
    let mut limit = ""
    for kv in split_top_level(body, ',') {
      if kv == "" {
        continue
      }
      guard split2(kv, ":") is Some((k, v_raw)) else {
        fail("Bad attachment kv: \{kv}")
      }
      let v = unquote(v_raw)
      match k {
        "field" => field = v
        "limit" => limit = v
        _ => fail("Unknown attachment key in \{format}.\{operation}: \{k}")
      }
    }
    guard !field.is_empty() && allowed.contains(limit) else {
      fail("Bad attachment \{format}.\{operation}: \{field}/\{limit}")
    }
    out.push({ field, limit, })
  }
  out
}

///|
fn parse_operations_mbt(
  format : String,
  helper_name : String,
  content : String,
  seen_ops : Map[String, Bool],
) -> Array[OpRow] raise {
  let rows : Array[OpRow] = []
  let prefix = "\{helper_name}("
  let lines = content.split("\n").map(v => v.trim().to_owned()).collect()
  let mut li = 0
  while li < lines.length() {
    let start_line = lines[li]
    guard start_line.has_prefix(prefix) else {
      li += 1
      continue
    }
    let buf = StringBuilder()
    buf.write_string(start_line)
    let mut st = (0, false, false)
    let mut cursor = li
    while true {
      for ci in 0..<lines[cursor].length() {
        let cu = lines[cursor].code_unit_at(ci).to_int()
        st = match (st.1, st.2, cu) {
          (true, true, _) => (st.0, true, false)
          (true, false, 92) => (st.0, true, true)
          (true, false, 34) => (st.0, false, false)
          (false, _, 34) => (st.0, true, false)
          (false, _, 40) => (st.0 + 1, false, false)
          (false, _, 41) => (st.0 - 1, false, false)
          _ => st
        }
      }
      if st.0 == 0 && !st.1 {
        break
      }
      cursor += 1
      guard cursor < lines.length() else {
        fail("Unterminated operation entry in \{format}: \{start_line}")
      }
      buf.write_string(" \{lines[cursor]}")
    }
    li = cursor + 1
    let line = trim(buf.to_string())
    guard line.strip_prefix(prefix) is Some(rest_v) else { continue }
    let rest = rest_v.to_owned()
    let trimmed = match rest.strip_suffix("),") {
      Some(r) => r.to_owned()
      None =>
        match rest.strip_suffix(")") {
          Some(r) => r.to_owned()
          None => fail("Bad op in \{format}: \{line}")
        }
    }
    let args = split_top_level(trimmed, ',').filter(item => item != "")
    guard args.length() >= 3 else { fail("Short op in \{format}: \{line}") }
    let (operation, request_type, result_type) = (
      unquote(args[0]),
      unquote(args[1]),
      unquote(args[2]),
    )
    guard operation != "" &&
      is_pascal_ascii_ident(request_type) &&
      is_pascal_ascii_ident(result_type) else {
      fail(
        "Bad op sig in \{format}.\{operation}: \{request_type}/\{result_type}",
      )
    }
    guard !seen_ops.contains(operation) else {
      fail("Duplicate operation in \{format}: \{operation}")
    }
    seen_ops[operation] = true
    let row : OpRow = {
      operation,
      wire_operation: operation,
      request_type,
      result_type,
      visibility: "PublicCommand",
      access: "ReadOnly",
      revision: "NoRevision",
      batchable: false,
      attachments: [],
      decode: "JsonValue",
    }
    for idx in 3..<args.length() {
      guard split2(args[idx], "=") is Some((key, val)) else {
        fail("Bad opt: \{args[idx]}")
      }
      match key {
        "wire_operation" => row.wire_operation = unquote(val)
        "visibility" => row.visibility = val
        "access" => row.access = val
        "revision" => row.revision = val
        "batchable" => row.batchable = val == "true"
        "decode" => row.decode = val
        "attachments" =>
          row.attachments = parse_attachments(format, operation, val)
        _ => fail("Unknown operation option in \{format}: \{key}")
      }
    }
    rows.push(row)
  }
  rows
}
