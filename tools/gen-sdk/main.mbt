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
    @fs.write_file(path, content)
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
  let check_only = @env.args().contains("--check")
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
  let common_structs = parse_mbti_structs(
    @fs.read_file("modules/protocol/src/common/pkg.generated.mbti").text(),
  )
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
    let structs = parse_mbti_structs(
      @fs.read_file("\{dir}/pkg.generated.mbti").text(),
    )
    let renames : Map[String, String] = Map([])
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
    outputs.push(("packages/\{fmt}/src/core/protocol.generated.ts", emitted))
  }
  let common_allowlist = [
    "ActionRequest", "BytesRequest", "OperationRequest", "ProtocolError",
  ]
  for s in common_structs {
    if !is_scalar_struct(s.name) &&
      !common_allowlist.contains(s.name) &&
      !common_visited.contains(s.name) {
      fail("Orphaned struct in common: \{s.name}")
    }
  }
  write_or_check(
    "packages/wasm/src/protocol-manifest.generated.ts",
    emit_manifest_file(sdk_abi, common_structs, common_renames, counts),
    check_only,
  )
  for pair in outputs {
    write_or_check(pair.0, pair.1, check_only)
  }
}
