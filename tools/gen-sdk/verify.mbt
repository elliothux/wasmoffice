///|
async fn list_mbt_files(dir : String) -> Array[String] {
  let files = @fs.readdir(dir).filter(e => {
    e.has_suffix(".mbt") &&
    !e.has_suffix("_test.mbt") &&
    !e.has_suffix("_wbtest.mbt")
  })
  files.sort()
  files
}

///|
fn strip_line_comment(line : String) -> String {
  let mut in_str = false
  let mut esc = false
  for i in 0..<line.length() {
    let cu = line.code_unit_at(i).to_int()
    if in_str {
      if esc {
        esc = false
      } else if cu == 92 {
        esc = true
      } else if cu == 34 {
        in_str = false
      }
    } else if cu == 34 {
      in_str = true
    } else if cu == 47 && i + 1 < line.length() && line.code_unit_at(i + 1).to_int() == 47 {
      return line[:i].to_owned()
    }
  }
  line
}

///|
fn parse_shared_ops(src : String, fn_name : String) -> Array[String] raise {
  let ops : Array[String] = []
  let seen : Map[String, Bool] = Map([])
  let mut in_fn = false
  for lv in src.split("\n") {
    let raw = strip_line_comment(lv.to_owned())
    if raw.has_prefix("pub fn \{fn_name}(") {
      in_fn = true
    } else if in_fn {
      if raw == "}" {
        break
      }
      let mut cursor = raw
      while cursor.find("operation == \"") is Some(i) {
        let rest = cursor[i + 14:].to_owned()
        guard rest.find("\"") is Some(q) else {
          fail("Unterminated string literal in \{fn_name}: \{raw}")
        }
        let op = rest[:q].to_owned()
        guard !seen.contains(op) else {
          fail("Duplicate shared op in \{fn_name}: \{op}")
        }
        seen[op] = true
        ops.push(op)
        cursor = rest[q + 1:].to_owned()
      }
    }
  }
  guard !ops.is_empty() else { fail("No ops found in \{fn_name}") }
  ops
}

///|
fn parse_recovery_ops(src : String) -> Array[String] raise {
  parse_shared_ops(src, "is_recovery_step")
}

///|
fn parse_font_control_ops(src : String) -> Array[String] raise {
  parse_shared_ops(src, "is_font_control_op")
}

///|
async fn collect_bridge_handlers(
  format : String,
  recovery_ops : Array[String],
) -> Map[String, Bool] {
  let dir = "modules/bridge/src/\{format}"
  let handlers : Map[String, Bool] = Map([])
  let mut has_recovery = false
  let mut has_font_control = false
  for name in list_mbt_files(dir) {
    let text = @fs.read_file("\{dir}/\{name}").text()
    if text.contains("@common.is_recovery_step(") {
      has_recovery = true
    }
    if text.contains("@common.preserves_output_on_font_control(") {
      has_font_control = true
    }
    let mut st = 0
    for lv in text.split("\n") {
      let raw = lv.to_owned()
      if st == 0 && raw.has_prefix("let ") && raw.contains("_handlers : Map[") {
        st = if raw.contains("= {") { 2 } else { 1 }
      } else if st == 1 && raw.contains("= {") {
        st = 2
      } else if st == 2 && raw == "}" {
        st = 0
      } else if st == 2 && raw.strip_prefix("  \"") is Some(after_v) {
        let after = after_v.to_owned()
        if after.find("\"") is Some(q) && after[q + 1:].trim().has_prefix(":") {
          let op_name = after[:q].to_owned()
          guard !handlers.contains(op_name) else {
            fail("Duplicate bridge handler in \{format}: \{op_name}")
          }
          handlers[op_name] = true
        }
      }
    }
  }
  if has_recovery || has_font_control {
    for op_name in recovery_ops {
      guard !handlers.contains(op_name) else {
        fail("Duplicate shared bridge handler in \{format}: \{op_name}")
      }
      handlers[op_name] = true
    }
  }
  handlers
}

///|
fn verify_bridge_parity(
  format : String,
  rows : Array[OpRow],
  bridge : Map[String, Bool],
) -> Unit raise {
  let covered : Map[String, Bool] = Map([])
  for row in rows {
    guard bridge.contains(row.wire_operation) else {
      fail(
        "Protocol \{format} references unknown bridge handler: \{row.wire_operation} (operation \{row.operation})",
      )
    }
    covered[row.wire_operation] = true
  }
  let missing = bridge.keys().filter(name => !covered.contains(name)).collect()
  missing.sort()
  if !missing.is_empty() {
    let names = missing.join(", ")
    fail(
      "Bridge handlers missing from modules/protocol/src/\{format}/operations.mbt: \{names}",
    )
  }
}

///|
let scalar_structs : Array[String] = [
  "OperationSpec", "AttachmentField", "RequestInt", "RequestInt64", "DecimalOffset64",
  "RequestNumber", "Utf16Offset", "AttachmentSlot", "NullableAttachmentSlot", "OutputSlot",
  "NullableOutputSlot", "SceneSlot",
]

///|
fn is_scalar_struct(name : String) -> Bool {
  scalar_structs.contains(name) ||
  name.has_prefix("RequiredNullable[") ||
  name.has_prefix("QueryNullable[")
}

///|
fn is_attachment_type(raw : String) -> Bool {
  let t = trim(raw)
  let base = t.strip_suffix("?").map(v => trim(v.to_owned())).unwrap_or(t)
  if pair_inner(base, "@common.RequiredNullable[", "]") is Some(inner) {
    return is_attachment_type(inner)
  }
  let s = base.strip_prefix("@common.").map(v => v.to_owned()).unwrap_or(base)
  s == "AttachmentSlot" || s == "NullableAttachmentSlot"
}

///|
fn expected_nested_attachments(
  format : String,
  operation : String,
) -> Array[String] {
  match (format, operation) {
    ("pptx", "editPptxObjects") =>
      ["change.bytes", "change.poster", "change.header"]
    ("pptx", "editPptxSlides") => ["change.bytes"]
    ("docx", "editPicture") => ["picture.bytes"]
    ("docx", "setWatermark") => ["value.image.bytes"]
    _ => []
  }
}

///|
fn verify_attachment_metadata(
  format : String,
  rows : Array[OpRow],
  structs : Array[StructSpec],
  common_structs : Array[StructSpec],
) -> Unit raise {
  let by_name : Map[String, StructSpec] = Map([])
  for s in common_structs {
    by_name[s.name] = s
  }
  for s in structs {
    by_name[s.name] = s
  }
  for row in rows {
    guard by_name.get(row.request_type) is Some(spec) else { continue }
    let expected : Map[String, Bool] = Map([])
    let root_fields : Map[String, Bool] = Map([])
    for f in spec.fields {
      root_fields[f.name] = true
      if is_attachment_type(f.ty) {
        expected[f.name] = true
      }
    }
    let expected_nested = expected_nested_attachments(format, row.operation)
    let declared : Map[String, Bool] = Map([])
    for att in row.attachments {
      guard !declared.contains(att.field) else {
        fail("Duplicate attachment \{format}.\{row.operation}: \{att.field}")
      }
      if att.field.find(".") is Some(dot) {
        let root = att.field[:dot].to_owned()
        guard root_fields.contains(root) else {
          fail(
            "Unknown nested attachment root \{format}.\{row.operation}: \{att.field}",
          )
        }
        guard expected_nested.contains(att.field) else {
          fail(
            "Unexpected or misspelled nested attachment \{format}.\{row.operation}: \{att.field}",
          )
        }
      } else {
        guard expected.contains(att.field) else {
          fail("Non-attachment field \{format}.\{row.operation}: \{att.field}")
        }
      }
      declared[att.field] = true
    }
    for field, _ in expected {
      guard declared.contains(field) else {
        fail("Missing attachment \{format}.\{row.operation}: \{field}")
      }
    }
    for nested in expected_nested {
      guard declared.contains(nested) else {
        fail("Missing nested attachment \{format}.\{row.operation}: \{nested}")
      }
    }
  }
}

///|
fn collect_refs(
  ty : String,
  known : Map[String, StructSpec],
  common : Map[String, StructSpec],
  visited : Map[String, Bool],
  common_visited : Map[String, Bool],
) -> Unit {
  let t = trim(ty)
  if t.strip_suffix("?") is Some(inner) {
    collect_refs(inner.to_owned(), known, common, visited, common_visited)
    return
  }
  for prefix in ["@common.RequiredNullable[", "Array[", "Map[String, "] {
    if pair_inner(t, prefix, "]") is Some(inner) {
      collect_refs(inner, known, common, visited, common_visited)
      return
    }
  }
  let s = t.strip_prefix("@common.").map(v => v.to_owned()).unwrap_or(t)
  let target_spec = if known.get(t) is Some(spec) && !visited.contains(t) {
    visited[t] = true
    Some(spec)
  } else if common.get(s) is Some(spec) && !common_visited.contains(s) {
    common_visited[s] = true
    Some(spec)
  } else {
    None
  }
  if target_spec is Some(spec) {
    match spec.alias_target {
      Some(tgt) => collect_refs(tgt, known, common, visited, common_visited)
      None =>
        for f in spec.fields {
          collect_refs(f.ty, known, common, visited, common_visited)
        }
    }
  }
}

///|
fn verify_no_orphaned_structs(
  format : String,
  structs : Array[StructSpec],
  common_by_name : Map[String, StructSpec],
  rows : Array[OpRow],
  common_visited : Map[String, Bool],
) -> Unit raise {
  let by_name : Map[String, StructSpec] = Map([])
  for s in structs {
    if !is_scalar_struct(s.name) {
      by_name[s.name] = s
    }
  }
  let visited : Map[String, Bool] = Map([])
  for row in rows {
    collect_refs(
      row.request_type,
      by_name,
      common_by_name,
      visited,
      common_visited,
    )
    collect_refs(
      row.result_type,
      by_name,
      common_by_name,
      visited,
      common_visited,
    )
  }
  for s in structs {
    if !is_scalar_struct(s.name) && !visited.contains(s.name) {
      fail("Orphaned struct in \{format}: \{s.name}")
    }
  }
}

///|
fn is_opaque_json_type(
  name : String,
  by_name : Map[String, StructSpec],
) -> Bool {
  match by_name.get(name) {
    Some(spec) =>
      match spec.alias_target {
        Some(target) => {
          let t = trim(target)
          t == "Json" || t == "@json.Json" || is_opaque_json_type(t, by_name)
        }
        None => false
      }
    None => false
  }
}

