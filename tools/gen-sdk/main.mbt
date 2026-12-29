///|
async fn write_or_check(
  path : String,
  content : String,
  check_only : Bool,
) -> Unit {
  if check_only {
    guard @fs.exists(path) && @fs.read_file(path).text() == content else {
      fail("Generated file drifted or missing (run `bun run gen:sdk`): \{path}")
    }
  } else {
    if parent_dir(path) is Some(dir) {
      @fs.mkdir(dir, recursive=true, allow_exist=true)
    }
    @fs.write_file(path, content)
  }
}

///|
fn parse_out_dir(args : Array[String]) -> String? raise {
  let mut i = 0
  while i < args.length() {
    if args[i] == "--out-dir" {
      guard i + 1 < args.length() && args[i + 1] != "" else {
        fail("Missing value for --out-dir")
      }
      return Some(args[i + 1].trim_end(chars="/").to_owned())
    }
    if args[i].strip_prefix("--out-dir=") is Some(val) {
      let dir = val.to_owned().trim_end(chars="/").to_owned()
      guard dir != "" else { fail("Missing value for --out-dir") }
      return Some(dir)
    }
    i += 1
  }
  None
}

///|
fn resolve_output_path(out_dir : String?, rel : String) -> String {
  match out_dir {
    Some(dir) => "\{dir}/\{rel}"
    None => rel
  }
}

///|
fn verify_abi_version(scalars : String, sdk_abi : Int32) -> Unit raise {
  let prefix = "pub const AbiVersion : Int32 = "
  let mut matched = false
  for lv in scalars.split("\n") {
    if lv.to_owned().trim().to_owned().strip_prefix(prefix) is Some(rest) {
      let rhs = rest.to_owned().trim().to_owned()
      guard rhs == "\{sdk_abi}" else {
        fail(
          "scalars.mbt AbiVersion (\{rhs}) != sdk-release.json abi \{sdk_abi}",
        )
      }
      matched = true
    }
  }
  guard matched else { fail("Missing AbiVersion constant in scalars.mbt") }
}

///|
async fn main {
  let args = @env.args()
  let check_only = args.contains("--check")
  let out_dir = parse_out_dir(args)
  guard @fs.read_file("sdk-release.json").json()
    is { "abi": Number(abi_num, ..), .. } else {
    fail("sdk-release.json must specify numeric abi")
  }
  let sdk_abi = abi_num.to_int()
  guard abi_num > 0.0 && abi_num == sdk_abi.to_double() else {
    fail("sdk-release.json abi must be a positive integer")
  }
  verify_abi_version(
    @fs.read_file("modules/protocol/src/common/scalars.mbt").text(),
    sdk_abi,
  )
  let recovery_ops = parse_recovery_ops(
    @fs.read_file("modules/bridge/src/common/recovery.mbt").text(),
  )
  recovery_ops.append(
    parse_font_control_ops(
      @fs.read_file("modules/bridge/src/common/font-control.mbt").text(),
    ),
  )
  let common_mbti = @fs.read_file(
    "modules/protocol/src/common/pkg.generated.mbti",
  ).text()
  let common_structs = parse_mbti_structs(common_mbti)
  let common_enums = parse_mbti_enums(common_mbti)
  let common_known : Map[String, Bool] = Map([])
  let common_by_name : Map[String, StructSpec] = Map([])
  for s in common_structs {
    if !is_scalar_struct(s.name) {
      common_known[s.name] = true
      common_by_name[s.name] = s
    }
  }
  let common_renames : Map[String, String] = Map([])
  for f in list_mbt_files("modules/protocol/src/common") {
    parse_struct_renames(
      @fs.read_file("modules/protocol/src/common/\{f}").text(),
      common_renames,
    )
  }
  let common_visited : Map[String, Bool] = Map([])
  let counts : Array[(String, Int32, Int32, Int32, Int32)] = []
  let summaries : Array[SummaryEntry] = []
  let entries : Array[FormatEntry] = []
  let outputs : Array[(String, String)] = []
  for
    triple in [
      ("xlsx", "xop", "Xlsx"),
      ("docx", "dop", "Docx"),
      ("pptx", "pop", "Pptx"),
      ("pdf", "fop", "Pdf"),
    ] {
    let (fmt, helper, cap) = triple
    let dir = "modules/protocol/src/\{fmt}"
    let mbti = @fs.read_file("\{dir}/pkg.generated.mbti").text()
    let structs = parse_mbti_structs(mbti)
    let enums = parse_mbti_enums(mbti)
    let renames : Map[String, String] = Map([])
    for key, value in common_renames {
      renames[key] = value
    }
    let rows : Array[OpRow] = []
    let seen_ops : Map[String, Bool] = Map([])
    for file in list_mbt_files(dir) {
      let src = @fs.read_file("\{dir}/\{file}").text()
      parse_struct_renames(src, renames)
      if file.has_prefix("operations") {
        rows.append(parse_operations_mbt(fmt, helper, src, seen_ops))
      }
    }
    guard !rows.is_empty() else { fail("No ops for \{fmt}") }
    verify_no_orphaned_structs(
      fmt, structs, common_by_name, rows, common_visited,
    )
    verify_attachment_metadata(fmt, rows, structs, common_structs)
    verify_bridge_parity(fmt, rows, collect_bridge_handlers(fmt, recovery_ops))
    let pub_n = rows.filter(r => r.visibility == "PublicCommand").length()
    let bat_n = rows
      .filter(r => r.visibility == "PublicCommand" && r.batchable)
      .length()
    let (emitted, typed_res_n) = emit_format_file(
      fmt, cap, structs, common_known, renames, rows,
    )
    counts.push((fmt, pub_n, rows.length() - pub_n, bat_n, typed_res_n))
    summaries.push({
      fmt,
      public_count: pub_n,
      internal_count: rows.length() - pub_n,
      batchable_count: bat_n,
      typed_result_count: typed_res_n,
    })
    entries.push({ fmt, cap, structs, renames, rows, enums })
    outputs.push(("packages/\{fmt}/src/core/protocol.generated.ts", emitted))
  }
  let common_allowlist = [
    "ActionRequest", "BytesRequest", "OperationRequest", "ProtocolError",
    "CollaborationBudget", "CollaborationOpId", "CollaborationIdentity",
    "CollaborationAttachmentRef", "CollaborationTxEnvelope",
    "CollaborationAckReceipt", "CollaborationGapRequest", "CollaborationReject",
    "CollaborationConflict", "CollaborationCommitSummary",
  ]
  for s in common_structs {
    if !is_scalar_struct(s.name) &&
      !common_allowlist.contains(s.name) &&
      !common_visited.contains(s.name) {
      fail("Orphaned struct in common: \{s.name}")
    }
  }
  let rust_out = emit_rust_file(
    sdk_abi, common_structs, common_renames, common_enums, entries,
  )
  let python_out = emit_python_file(
    sdk_abi, common_structs, common_renames, common_enums, entries, summaries,
  )
  write_or_check(
    resolve_output_path(
      out_dir, "packages/wasm/src/protocol-manifest.generated.ts",
    ),
    emit_manifest_file(sdk_abi, common_structs, common_renames, counts),
    check_only,
  )
  for pair in outputs {
    write_or_check(resolve_output_path(out_dir, pair.0), pair.1, check_only)
  }
  write_or_check(
    resolve_output_path(
      out_dir, "native/crates/wasmoffice-host/src/protocol.generated.rs",
    ),
    rust_out,
    check_only,
  )
  write_or_check(
    resolve_output_path(
      out_dir, "bindings/python/src/wasmoffice/protocol_generated.py",
    ),
    python_out,
    check_only,
  )
}
