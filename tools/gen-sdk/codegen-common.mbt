///|
struct EnumVariantSpec {
  name : String
  payload : String?
}

///|
struct EnumSpec {
  name : String
  variants : Array[EnumVariantSpec]
}

///|
struct FormatEntry {
  fmt : String
  cap : String
  structs : Array[StructSpec]
  renames : Map[String, String]
  rows : Array[OpRow]
  enums : Array[EnumSpec]
}

///|
struct SummaryEntry {
  fmt : String
  public_count : Int32
  internal_count : Int32
  batchable_count : Int32
  typed_result_count : Int32
}

///|
enum TypeExpr {
  TyInt32
  TyInt64
  TyDecimalOffset64
  TyDouble
  TyBool
  TyString
  TyUnit
  TyJson
  TyProfile
  TyAttachmentSlot
  TyNullableAttachmentSlot
  TyOutputSlot
  TyNullableOutputSlot
  TySceneSlot
  TyPdfPageRef
  TyOptional(TypeExpr)
  TyRequiredNullable(TypeExpr)
  TyArray(TypeExpr)
  TyMap(TypeExpr)
  TyNamed(String)
}

///|
enum SlotKind {
  NotSlot
  RequiredSlot
  OptionalSlot
  RequiredNullableSlot
  OptionalNullableSlot
}

///|
fn parse_mbti_enums(content : String) -> Array[EnumSpec] raise {
  let enums : Array[EnumSpec] = []
  let lines = content.split("\n").map(v => v.trim().to_owned()).collect()
  let mut i = 0
  while i < lines.length() {
    if pair_inner(lines[i], "pub(all) enum ", " {") is Some(name_raw) {
      let name = trim(name_raw)
      let variants : Array[EnumVariantSpec] = []
      i += 1
      while i < lines.length() && lines[i] != "}" {
        let line = lines[i]
        if line != "" {
          if line.strip_suffix(")") is Some(before_close) &&
            split2(before_close.to_owned(), "(") is Some((vname, payload)) {
            variants.push({ name: trim(vname), payload: Some(trim(payload)) })
          } else {
            guard split2(line, "(") is None else {
              fail("Malformed enum variant in \{name}: \{line}")
            }
            variants.push({ name: line, payload: None })
          }
        }
        i += 1
      }
      enums.push({ name, variants })
    }
    i += 1
  }
  enums
}

///|
fn parse_type_expr(
  raw : String,
  known_names : Map[String, Bool],
) -> TypeExpr raise {
  let t = trim(raw)
  if t.strip_suffix("?") is Some(inner) {
    return TyOptional(parse_type_expr(inner.to_owned(), known_names))
  }
  if pair_inner(t, "@common.RequiredNullable[", "]") is Some(inner) {
    return TyRequiredNullable(parse_type_expr(inner, known_names))
  }
  if pair_inner(t, "RequiredNullable[", "]") is Some(inner) {
    return TyRequiredNullable(parse_type_expr(inner, known_names))
  }
  if pair_inner(t, "Array[", "]") is Some(inner) {
    return TyArray(parse_type_expr(inner, known_names))
  }
  if pair_inner(t, "Map[String, ", "]") is Some(inner) {
    return TyMap(parse_type_expr(inner, known_names))
  }
  let stripped = t.strip_prefix("@common.").map(v => v.to_owned()).unwrap_or(t)
  match stripped {
    "Int" | "Int32" | "RequestInt" | "Utf16Offset" => TyInt32
    "Int64" | "RequestInt64" => TyInt64
    "DecimalOffset64" => TyDecimalOffset64
    "Double" | "RequestNumber" => TyDouble
    "Bool" => TyBool
    "String" => TyString
    "Unit" => TyUnit
    "@json.Json" | "Json" => TyJson
    "RequestProfile" => TyProfile
    "AttachmentSlot" => TyAttachmentSlot
    "NullableAttachmentSlot" => TyNullableAttachmentSlot
    "OutputSlot" => TyOutputSlot
    "NullableOutputSlot" => TyNullableOutputSlot
    "SceneSlot" => TySceneSlot
    "PdfPageRef" => TyPdfPageRef
    _ if known_names.contains(t) || known_names.contains(stripped) =>
      TyNamed(stripped)
    _ => fail("Unsupported MoonBit protocol type for SDK codegen: \{t}")
  }
}

///|
fn attachment_slot_kind(ty : TypeExpr) -> SlotKind {
  match ty {
    TyAttachmentSlot => RequiredSlot
    TyNullableAttachmentSlot => RequiredNullableSlot
    TyOptional(TyAttachmentSlot) => OptionalSlot
    TyOptional(TyNullableAttachmentSlot) => OptionalNullableSlot
    TyRequiredNullable(TyAttachmentSlot) => RequiredNullableSlot
    TyOptional(TyRequiredNullable(TyAttachmentSlot)) => OptionalNullableSlot
    _ => NotSlot
  }
}

///|
fn struct_has_attachment_slot(
  spec : StructSpec,
  known_names : Map[String, Bool],
) -> Bool raise {
  for f in spec.fields {
    if !(f.name == "placeholder" && f.ty == "Unit?") {
      match attachment_slot_kind(parse_type_expr(f.ty, known_names)) {
        NotSlot => ()
        _ => return true
      }
    }
  }
  false
}

///|
fn wire_field_name(
  struct_name : String,
  field_name : String,
  renames : Map[String, String],
) -> String {
  renames.get("\{struct_name}.\{field_name}").unwrap_or(field_name)
}

///|
fn to_snake_case(name : String) -> String {
  let out = StringBuilder()
  let len = name.length()
  for i in 0..<len {
    let cu = name.code_unit_at(i).to_int()
    if cu >= 65 && cu <= 90 {
      if i > 0 {
        let prev = name.code_unit_at(i - 1).to_int()
        let prev_is_lower_or_digit = (prev >= 97 && prev <= 122) ||
          (prev >= 48 && prev <= 57)
        let next_is_lower = i + 1 < len &&
          name.code_unit_at(i + 1).to_int() >= 97 &&
          name.code_unit_at(i + 1).to_int() <= 122
        if prev != 95 && (prev_is_lower_or_digit || next_is_lower) {
          out.write_char('_')
        }
      }
      out.write_char((cu + 32).unsafe_to_char())
    } else {
      out.write_char(cu.unsafe_to_char())
    }
  }
  out.to_string()
}

///|
fn capitalize_first(s : String) -> String {
  if s.is_empty() {
    return s
  }
  let cu = s.code_unit_at(0).to_int()
  if cu >= 97 && cu <= 122 {
    let buf = StringBuilder()
    buf.write_char((cu - 32).unsafe_to_char())
    buf.write_string(s[1:].to_owned())
    buf.to_string()
  } else {
    s
  }
}

///|
let rust_raw_keywords : Array[String] = [
  "as", "break", "const", "continue", "else", "enum", "extern", "false", "fn", "for",
  "if", "impl", "in", "let", "loop", "match", "mod", "move", "mut", "pub", "ref",
  "return", "static", "struct", "trait", "true", "type", "unsafe", "use", "where",
  "while", "async", "await", "dyn", "abstract", "become", "box", "do", "final", "macro",
  "override", "priv", "typeof", "unsized", "virtual", "yield", "try", "gen",
]

///|
let rust_non_raw_keywords : Array[String] = ["self", "Self", "super", "crate"]

///|
fn escape_rust_ident(s : String) -> String {
  if rust_non_raw_keywords.contains(s) {
    "\{s}_"
  } else if rust_raw_keywords.contains(s) {
    "r#\{s}"
  } else {
    s
  }
}

///|
let python_hard_keywords : Array[String] = [
  "False", "None", "True", "and", "as", "assert", "async", "await", "break", "class",
  "continue", "def", "del", "elif", "else", "except", "finally", "for", "from", "global",
  "if", "import", "in", "is", "lambda", "nonlocal", "not", "or", "pass", "raise",
  "return", "try", "while", "with", "yield",
]

///|
let python_soft_keywords : Array[String] = ["match", "case", "type"]

///|
fn is_python_hard_keyword(s : String) -> Bool {
  python_hard_keywords.contains(s)
}

///|
fn escape_python_ident(s : String) -> String {
  if python_hard_keywords.contains(s) || python_soft_keywords.contains(s) {
    "\{s}_"
  } else {
    s
  }
}

///|
fn command_type_name(cap : String, operation : String) -> String {
  let op_pascal = capitalize_first(operation)
  if op_pascal.to_lower().contains(cap.to_lower()) {
    "\{op_pascal}Command"
  } else {
    "\{cap}\{op_pascal}Command"
  }
}

///|
/// Literal discriminant field for operations that share a wire handler.
fn shared_wire_override(key : String) -> (String, String, Bool)? {
  // Returns (wire_field, raw_literal, is_string)
  match key {
    "docx.previewInk" => Some(("action", "preview", true))
    "docx.insertInk" => Some(("action", "insert", true))
    "docx.eraseInk" => Some(("action", "erase", true))
    "docx.imageSource" => Some(("header", "true", false))
    "docx.imageBytes" => Some(("header", "false", false))
    _ => None
  }
}

///|
fn has_nested_attachments(format : String, operation : String) -> Bool {
  !expected_nested_attachments(format, operation).is_empty()
}

///|
fn parent_dir(path : String) -> String? {
  match path.rev_find("/") {
    Some(idx) if idx > 0 => Some(path[:idx].to_owned())
    _ => None
  }
}

///|
fn collect_known_names(
  common_structs : Array[StructSpec],
  common_enums : Array[EnumSpec],
  entries : Array[FormatEntry],
) -> Map[String, Bool] {
  let known : Map[String, Bool] = Map([])
  for s in common_structs {
    if !is_scalar_struct(s.name) {
      known[s.name] = true
    }
  }
  for e in common_enums {
    known[e.name] = true
  }
  for entry in entries {
    for s in entry.structs {
      if !is_scalar_struct(s.name) {
        known[s.name] = true
      }
    }
    for e in entry.enums {
      known[e.name] = true
    }
  }
  known
}

///|
fn collect_struct_refs_for_codegen(
  ty : TypeExpr,
  by_name : Map[String, StructSpec],
  known_names : Map[String, Bool],
  visited : Map[String, Bool],
) -> Unit raise {
  match ty {
    TyOptional(inner)
    | TyRequiredNullable(inner)
    | TyArray(inner)
    | TyMap(inner) =>
      collect_struct_refs_for_codegen(inner, by_name, known_names, visited)
    TyNamed(name) =>
      if by_name.get(name) is Some(spec) && !visited.contains(name) {
        visited[name] = true
        match spec.alias_target {
          Some(tgt) =>
            collect_struct_refs_for_codegen(
              parse_type_expr(tgt, known_names),
              by_name,
              known_names,
              visited,
            )
          None =>
            for f in spec.fields {
              if !(f.name == "placeholder" && f.ty == "Unit?") {
                collect_struct_refs_for_codegen(
                  parse_type_expr(f.ty, known_names),
                  by_name,
                  known_names,
                  visited,
                )
              }
            }
        }
      }
    _ => ()
  }
}

///|
fn build_struct_index(
  common_structs : Array[StructSpec],
  entries : Array[FormatEntry],
) -> Map[String, StructSpec] {
  let by_name : Map[String, StructSpec] = Map([])
  for s in common_structs {
    if !is_scalar_struct(s.name) {
      by_name[s.name] = s
    }
  }
  for entry in entries {
    for s in entry.structs {
      if !is_scalar_struct(s.name) {
        by_name[s.name] = s
      }
    }
  }
  by_name
}

///|
fn is_empty_struct(spec : StructSpec) -> Bool {
  for f in spec.fields {
    if !(f.name == "placeholder" && f.ty == "Unit?") {
      return false
    }
  }
  true
}

///|
fn escape_string_literal(s : String) -> String {
  s.replace_all(old="\\", new="\\\\").replace_all(old="\"", new="\\\"")
}

///|
fn check_command_names_unique(entries : Array[FormatEntry]) -> Unit raise {
  let seen : Map[String, String] = Map([])
  for entry in entries {
    for row in entry.rows {
      if row.visibility != "PublicCommand" {
        continue
      }
      let cname = command_type_name(entry.cap, row.operation)
      let key = "\{entry.fmt}.\{row.operation}"
      match seen.get(cname) {
        Some(prev) =>
          fail("Generated Command name collision: \{cname} (\{prev} vs \{key})")
        None => seen[cname] = key
      }
    }
  }
}
