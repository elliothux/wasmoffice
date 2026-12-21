fn emit_structs(
  buf : StringBuilder,
  structs : Array[StructSpec],
  known : Map[String, Bool],
  renames : Map[String, String],
  used_common : Map[String, Bool],
) -> Unit raise {
  for s in structs {
    if is_scalar_struct(s.name) {
      continue
    }
    if s.name == "UnitResult" {
      buf.write_string("export type ProtocolUnitResult = null;\n\n")
      continue
    }
    if s.alias_target is Some(target) {
      let (ts_ty, opt) = map_mbt_type(target, known, used_common)
      let rhs = if opt { "(\{ts_ty} | null)" } else { ts_ty }
      buf.write_string("export type Protocol\{s.name} = \{rhs};\n\n")
      continue
    }
    buf.write_string("export interface Protocol\{s.name} {\n")
    for f in s.fields {
      if f.name == "placeholder" && f.ty == "Unit?" {
        continue
      }
      let ft = trim(f.ty)
      if f.name == "sceneSlot" &&
        (ft == "@common.SceneSlot" || ft == "SceneSlot") {
        buf.write_string("  readonly flatScene: ArrayBuffer;\n")
        continue
      }
      if f.name == "sceneSlot" &&
        (ft == "@common.SceneSlot?" || ft == "SceneSlot?") {
        buf.write_string("  readonly flatScene?: ArrayBuffer | undefined;\n")
        continue
      }
      let (ts_ty, opt) = map_mbt_type(f.ty, known, used_common)
      let wire = renames.get("\{s.name}.\{f.name}").unwrap_or(f.name)
      buf.write_string(
        "  readonly " +
        (if opt {
          "\{wire}?: \{ts_ty} | undefined"
        } else {
          "\{wire}: \{ts_ty}"
        }) +
        ";\n",
      )
    }
    buf.write_string("}\n\n")
  }
}

///|
fn emit_op_list(
  buf : StringBuilder,
  v : String,
  t : String,
  ops : Array[String],
) -> Unit {
  ops.sort()
  let items = ops.map(op => "  \"\{op}\",\n").join("")
  buf.write_string(
    "export const \{v} = [\n\{items}] as const;\n\nexport type \{t} = (typeof \{v})[number];\n\n",
  )
}

///|
fn shared_wire_request(key : String) -> String? {
  match key {
    "docx.previewInk" =>
      Some(
        "Omit<ProtocolPreviewDocxInkRequest, \"action\"> & { readonly action: \"preview\" }",
      )
    "docx.insertInk" =>
      Some(
        "Omit<ProtocolInsertDocxInkRequest, \"action\"> & { readonly action: \"insert\" }",
      )
    "docx.eraseInk" =>
      Some(
        "Omit<ProtocolEraseDocxInkRequest, \"action\"> & { readonly action: \"erase\" }",
      )
    "docx.imageSource" =>
      Some(
        "Omit<ProtocolImageSourceRequest, \"header\"> & { readonly header: true }",
      )
    "docx.imageBytes" =>
      Some(
        "Omit<ProtocolImageSourceRequest, \"header\"> & { readonly header?: false | undefined }",
      )
    _ => None
  }
}

///|
fn emit_format_file(
  format : String,
  cap : String,
  structs : Array[StructSpec],
  common_known : Map[String, Bool],
  renames : Map[String, String],
  rows : Array[OpRow],
) -> (String, Int32) raise {
  let known : Map[String, Bool] = Map([])
  let by_name : Map[String, StructSpec] = Map([])
  for s in structs {
    known[s.name] = true
    by_name[s.name] = s
  }
  for name, _ in common_known {
    known["common:\{name}"] = true
  }
  let used_common : Map[String, Bool] = Map([])
  let body = StringBuilder()
  emit_structs(body, structs, known, renames, used_common)
  let pub_rows = rows.filter(r => r.visibility == "PublicCommand")
  emit_op_list(
    body,
    "\{format}PublicOperations",
    "\{cap}PublicOperation",
    pub_rows.map(r => r.operation),
  )
  emit_op_list(
    body,
    "\{format}InternalOperations",
    "\{cap}InternalOperation",
    rows.filter(r => r.visibility != "PublicCommand").map(r => r.operation),
  )
  emit_op_list(
    body,
    "\{format}BatchableOperations",
    "\{cap}BatchableOperation",
    pub_rows.filter(r => r.batchable).map(r => r.operation),
  )
  let sorted_rows = rows.copy()
  sorted_rows.sort_by((a, b) => a.operation.compare(b.operation))
  let mut typed_result_count = 0
  body.write_string(
    "export const \{format}OperationMeta: Readonly<Record<\{cap}PublicOperation | \{cap}InternalOperation, ProtocolOperationMeta>> = {\n",
  )
  for row in sorted_rows {
    let req_common = !known.contains(row.request_type) &&
      common_known.contains(row.request_type)
    let res_common = !known.contains(row.result_type) &&
      common_known.contains(row.result_type)
    let req_ok = known.contains(row.request_type) || req_common
    let res_ok = known.contains(row.result_type) || res_common
    if !req_ok || !res_ok {
      fail(
        "Untyped operation in \{format}.\{row.operation}: req=\{row.request_type}(\{req_ok}) res=\{row.result_type}(\{res_ok})",
      )
    }
    let res_typed = res_ok && !is_opaque_json_type(row.result_type, by_name)
    if res_typed {
      typed_result_count += 1
    }
    if req_common {
      used_common[row.request_type] = true
    }
    if res_common && row.decode != "DirectOutputBytes" {
      used_common[row.result_type] = true
    }
    let att_str = row.attachments
      .map(a => "{ field: \"\{a.field}\", limit: \"\{a.limit}\" }")
      .join(", ")
    let dec = row.decode.replace_all(old="\"", new="\\\"")
    body.write_string(
      "  \{row.operation}: { wire: \"\{row.wire_operation}\", visibility: \"\{row.visibility}\", access: \"\{row.access}\", revision: \"\{row.revision}\", batchable: \{row.batchable}, request: \"\{row.request_type}\", result: \"\{row.result_type}\", typedRequest: \{req_ok}, typedResult: \{res_typed}, attachments: [\{att_str}], decode: \"\{dec}\" },\n",
    )
  }
  body.write_string("};\n")
  let wire_counts : Map[String, Int32] = Map([])
  for r in sorted_rows {
    wire_counts[r.wire_operation] = wire_counts
      .get(r.wire_operation)
      .unwrap_or(0) +
      1
  }
  let reqs = sorted_rows
    .map(r => {
      let key = "\{format}.\{r.operation}"
      let rhs = match shared_wire_request(key) {
        Some(override_ty) => override_ty
        None =>
          if wire_counts.get(r.wire_operation).unwrap_or(0) > 1 {
            fail("Shared wire op missing discriminant: \{key}")
          } else {
            "Protocol\{r.request_type}"
          }
      }
      "  readonly \{r.operation}: \{rhs};\n"
    })
    .join("")
  let ress = sorted_rows
    .map(r => {
      let rhs = if r.decode == "DirectOutputBytes" {
        "Uint8Array"
      } else {
        "Protocol\{r.result_type}"
      }
      "  readonly \{r.operation}: \{rhs};\n"
    })
    .join("")
  body.write_string(
    "\nexport interface Protocol\{cap}RequestMap {\n\{reqs}}\n\nexport interface Protocol\{cap}ResultMap {\n\{ress}}\n\nexport type Protocol\{cap}PublicCommand = {\n  [K in \{cap}PublicOperation]: { readonly operation: K } & Protocol\{cap}RequestMap[K];\n}[\{cap}PublicOperation];\n\nexport type Protocol\{cap}PublicResult<C extends Protocol\{cap}PublicCommand> = Protocol\{cap}ResultMap[C[\"operation\"]];\n",
  )
  let imports = used_common.keys().collect()
  imports.sort()
  let imp = imports.map(n => "  Protocol\{n},\n").join("")
  (
    "// Generated by tools/gen-sdk from modules/protocol — do not edit manually.\nimport type {\n\{imp}  ProtocolOperationMeta,\n} from \"@wasmoffice/wasm/protocol-manifest\";\n\n\{body.to_string()}",
    typed_result_count,
  )
}

///|
fn emit_manifest_file(
  sdk_abi : Int32,
  common_structs : Array[StructSpec],
  renames : Map[String, String],
  counts : Array[(String, Int32, Int32, Int32, Int32)],
) -> String raise {
  let buf = StringBuilder()
  buf.write_string(
    "// Generated by tools/gen-sdk from modules/protocol — do not edit manually.\n\nexport const sdkProtocolAbi = \{sdk_abi} as const;\n\n",
  )
  let known : Map[String, Bool] = Map([])
  for s in common_structs {
    known[s.name] = true
  }
  emit_structs(buf, common_structs, known, renames, Map([]))
  let summary = counts
    .map(e => {
      "  \{e.0}: { publicCount: \{e.1}, internalCount: \{e.2}, batchableCount: \{e.3}, typedResultCount: \{e.4} },\n"
    })
    .join("")
  buf.write_string(
    "export type ProtocolVisibility = \"PublicCommand\" | \"InternalTransport\";\nexport type ProtocolAccess = \"ReadOnly\" | \"Mutating\" | \"Lifecycle\";\nexport type ProtocolRevisionPolicy = \"NoRevision\" | \"ExplicitRevision\" | \"OptionalRevision\";\n\nexport interface ProtocolAttachmentMeta {\n  readonly field: string;\n  readonly limit: string;\n}\n\nexport interface ProtocolOperationMeta {\n  readonly wire: string;\n  readonly visibility: ProtocolVisibility;\n  readonly access: ProtocolAccess;\n  readonly revision: ProtocolRevisionPolicy;\n  readonly batchable: boolean;\n  readonly request: string;\n  readonly result: string;\n  readonly typedRequest: boolean;\n  readonly typedResult: boolean;\n  readonly attachments: readonly ProtocolAttachmentMeta[];\n  readonly decode: string;\n}\n\nexport const protocolSummary = {\n\{summary}} as const;\n",
  )
  buf.to_string()
}
