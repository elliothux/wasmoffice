///|
async fn read_release_meta(repo : String) -> (String, Int32) {
  guard @fs.read_file("\{repo}/sdk-release.json").json()
    is { "version": String(version), "abi": Number(abi_num, ..), .. } else {
    fail("sdk-release.json must specify string version and numeric abi")
  }
  let abi = abi_num.to_int()
  guard abi_num > 0.0 && abi_num == abi.to_double() else {
    fail("sdk-release.json abi must be a positive integer")
  }
  (version, abi)
}

///|
let scoped_packages : Array[String] = [
  "wasm", "fonts", "web-core", "ui", "docx", "xlsx", "pptx", "pdf", "node", "react",
  "vue", "svelte", "solid", "web-element", "ai-review", "agent-core", "agent-mcp",
  "copilot", "dsh-wasmoffice", "collaboration", "collaboration-server",
]

///|
let packages_with_notice : Array[String] = [
  "wasm", "ui", "docx", "xlsx", "pptx", "pdf", "node", "react", "vue", "svelte",
  "solid", "web-element",
]

///|
let packages_with_unicode_license : Array[String] = ["wasm", "node", "react"]

///|
fn sha256_hex(bytes : Bytes) -> String {
  let out = StringBuilder()
  for byte in @crypto.sha256(bytes) {
    out.write_string(byte.to_int().to_string(radix=16).pad_start(2, '0'))
  }
  out.to_string()
}

///|
fn normalize_export_path(path : String) -> String {
  if path.has_prefix("./") {
    match path.strip_prefix("./") {
      Some(rest) => rest.to_owned()
      None => path
    }
  } else {
    path
  }
}

///|
fn collect_export_paths(exports_json : Json, out : Array[String]) -> Unit {
  match exports_json {
    String(path) => out.push(normalize_export_path(path))
    Object(map) =>
      for _, value in map {
        collect_export_paths(value, out)
      }
    Array(items) =>
      for item in items {
        collect_export_paths(item, out)
      }
    _ => ()
  }
}

///|
fn has_forbidden_ref(text : String) -> String? {
  if text.contains("internal/") {
    return Some("internal/")
  }
  if text.contains("test-lab/") {
    return Some("test-lab/")
  }
  if text.contains("references/") {
    return Some("references/")
  }
  if text.contains("@wasmoffice/devtools") {
    return Some("@wasmoffice/devtools")
  }
  if text.contains("/Users/") {
    return Some("/Users/")
  }
  if text.contains("/home/") {
    return Some("/home/")
  }
  if text.contains("C:\\Users\\") {
    return Some("C:\\Users\\")
  }
  if text.contains("\"workspace:") || text.contains("'workspace:") {
    return Some("workspace:")
  }
  None
}

///|
fn audit_dep_map(
  pkg_name : String,
  section : String,
  deps : Map[String, Json],
  sdk_version : String,
) -> Unit raise Failure {
  for dep_name, version_json in deps {
    guard dep_name != "@wasmoffice/devtools" else {
      fail("\{pkg_name} \{section} must not reference @wasmoffice/devtools")
    }
    guard version_json is String(version) else {
      fail("\{pkg_name} \{section}[\{dep_name}] must be a string")
    }
    guard !version.contains("workspace:") else {
      fail("\{pkg_name} \{section}[\{dep_name}] contains workspace: protocol")
    }
    if dep_name.has_prefix("@wasmoffice/") {
      guard version == sdk_version else {
        fail(
          "\{pkg_name} \{section}[\{dep_name}] version \{version} != \{sdk_version}",
        )
      }
    }
  }
}

///|
fn audit_package_json(
  short_name : String,
  pkg_json : Json,
  label : String,
  sdk_version : String,
) -> (Map[String, Json], Map[String, Json], Map[String, Json], Array[String]) raise Failure {
  let expected_name = "@wasmoffice/" + short_name
  guard pkg_json is Object(obj) else { fail("\{label} is not a JSON object") }
  guard obj.get("name") is Some(String(name)) && name == expected_name else {
    fail("\{label} name must be \{expected_name}")
  }
  guard obj.get("version") is Some(String(version)) && version == sdk_version else {
    fail("\{label} version must be \{sdk_version}")
  }
  guard obj.get("license") is Some(String(license)) && license == "Apache-2.0" else {
    fail("\{label} license must be Apache-2.0")
  }
  guard obj.get("description") is Some(String(desc)) &&
    !desc.trim().is_empty() else {
    fail("\{label} must declare a non-empty description")
  }
  guard obj.get("exports") is Some(Object(exports_map)) &&
    !exports_map.is_empty() else {
    fail("\{label} must declare non-empty exports")
  }
  let export_paths : Array[String] = []
  collect_export_paths(Json(exports_map), export_paths)
  let deps : Map[String, Json] = match obj.get("dependencies") {
    Some(Object(map)) => {
      audit_dep_map(expected_name, "dependencies", map, sdk_version)
      map
    }
    None => Map([])
    _ => fail("\{label} dependencies must be an object")
  }
  let peers : Map[String, Json] = match obj.get("peerDependencies") {
    Some(Object(map)) => {
      audit_dep_map(expected_name, "peerDependencies", map, sdk_version)
      map
    }
    None => Map([])
    _ => fail("\{label} peerDependencies must be an object")
  }
  if obj.get("optionalDependencies") is Some(Object(map)) {
    audit_dep_map(expected_name, "optionalDependencies", map, sdk_version)
  }
  let optional : Map[String, Json] = match obj.get("optionalDependencies") {
    Some(Object(map)) => map
    _ => Map([])
  }
  (deps, peers, optional, export_paths)
}

///|
fn assert_manifest_size(
  expected_size : Double,
  actual_len : Int32,
  label : String,
) -> Unit raise Failure {
  guard expected_size >= 0.0 &&
    expected_size == expected_size.floor() &&
    actual_len.to_double() == expected_size else {
    fail(
      "Manifest size mismatch for \{label}: declared \{expected_size}, actual \{actual_len}",
    )
  }
}

///|
async fn verify_asset_manifest(
  repo : String,
  sdk_version : String,
  sdk_abi : Int32,
) -> (
  Json,
  Map[String, String],
  Map[String, String],
  Map[String, String],
  String,
) {
  let manifest_path = "\{repo}/packages/wasm/dist/assets.manifest.json"
  let manifest_text = @fs.read_file(manifest_path).text()
  let manifest_json = @json.parse(manifest_text)
  guard manifest_json is Object(obj) else {
    fail("assets.manifest.json must be a JSON object")
  }
  for legacy_key in ["fonts", "defaultProfile", "profile"] {
    guard !obj.contains(legacy_key) else {
      fail("assets.manifest.json must not contain legacy key: \{legacy_key}")
    }
  }
  guard obj.get("version") is Some(String(v)) && v == sdk_version else {
    fail("assets.manifest.json version must be \{sdk_version}")
  }
  guard obj.get("abi") is Some(Number(abi, ..)) && abi == sdk_abi.to_double() else {
    fail("assets.manifest.json abi must be \{sdk_abi}")
  }
  guard obj.get("engines") is Some(Object(engines)) else {
    fail("assets.manifest.json missing engines")
  }
  guard obj.get("workers") is Some(Object(workers)) else {
    fail("assets.manifest.json missing workers")
  }
  guard obj.get("bundledFontsManifestSha256")
    is Some(String(bundled_fonts_sha)) else {
    fail("assets.manifest.json missing bundledFontsManifestSha256")
  }
  let worker_pkgs_text = @fs.read_file(
    "\{repo}/packages/wasm/dist/worker-packages.generated.json",
  ).text()
  guard @json.parse(worker_pkgs_text) is Object(worker_pkgs) else {
    fail("worker-packages.generated.json must be a JSON object")
  }
  let fonts_manifest_bytes = @fs.read_file(
    "\{repo}/packages/wasm/dist/fonts/fonts.manifest.json",
  ).binary()
  let actual_fonts_manifest_sha = sha256_hex(fonts_manifest_bytes)
  guard actual_fonts_manifest_sha == bundled_fonts_sha else {
    fail(
      "assets.manifest.json bundledFontsManifestSha256 mismatch: expected \{bundled_fonts_sha}, got \{actual_fonts_manifest_sha}",
    )
  }
  guard @json.parse(@fs.read_file("\{repo}/packages/wasm/dist/fonts/fonts.manifest.json").text())
    is { "files": Array(font_files), .. } &&
    font_files.length() == 1 else {
    fail("fonts.manifest.json must contain 1 bundled font file")
  }
  let engine_shas : Map[String, String] = Map([])
  let engine_sizes : Map[String, Json] = Map([])
  let worker_shas : Map[String, String] = Map([])
  let font_shas : Map[String, String] = Map([])
  font_shas["fonts/fonts.manifest.json"] = actual_fonts_manifest_sha
  for format in ["docx", "xlsx", "pptx", "pdf"] {
    guard engines.get(format)
      is Some(
        {
          "file": String(file),
          "sha256": String(expected),
          "size": Number(expected_size, ..),
          ..
        }
      ) else {
      fail("assets.manifest.json missing engine entry: \{format}")
    }
    let bytes = @fs.read_file("\{repo}/packages/wasm/dist/\{file}").binary()
    assert_manifest_size(expected_size, bytes.length(), "engine \{format} (\{file})")
    let actual = sha256_hex(bytes)
    guard actual == expected else {
      fail("Engine SHA-256 mismatch for \{format} (\{file})")
    }
    engine_shas[file] = expected
    engine_sizes[format] = Json(bytes.length().to_double())
    guard workers.get(format)
      is Some(
        {
          "file": String(worker_file),
          "sha256": String(worker_expected),
          "size": Number(worker_expected_size, ..),
          ..
        }
      ) else {
      fail("assets.manifest.json missing worker entry: \{format}")
    }
    guard worker_pkgs.get(format)
      is Some(
        {
          "file": String(wp_file),
          "sha256": String(wp_sha),
          "size": Number(wp_size, ..),
          ..
        }
      ) &&
      wp_file == worker_file &&
      wp_sha == worker_expected &&
      wp_size == worker_expected_size else {
      fail("worker-packages.generated.json mismatch for \{format}")
    }
    let worker_bytes = @fs.read_file(
      "\{repo}/packages/\{format}/dist/worker/index.js",
    ).binary()
    assert_manifest_size(
      worker_expected_size,
      worker_bytes.length(),
      "worker \{format}",
    )
    let worker_actual = sha256_hex(worker_bytes)
    guard worker_actual == worker_expected else {
      fail("Worker SHA-256 mismatch for \{format}")
    }
    worker_shas[format] = worker_expected
  }
  for font in font_files {
    guard font
      is {
        "file": String(file),
        "fileSha256": String(expected),
        "bytes": Number(expected_size, ..),
        ..
      } else {
      fail("Invalid font entry in fonts.manifest.json")
    }
    let rel = "fonts/" + file
    let bytes = @fs.read_file("\{repo}/packages/wasm/dist/\{rel}").binary()
    assert_manifest_size(expected_size, bytes.length(), "font \{rel}")
    guard sha256_hex(bytes) == expected else {
      fail("Font SHA-256 mismatch for \{rel}")
    }
    font_shas[rel] = expected
  }
  guard obj.get("inspect")
    is Some(
      {
        "file": String(inspect_file),
        "sha256": String(inspect_expected),
        "size": Number(inspect_expected_size, ..),
        ..
      }
    ) else {
    fail("assets.manifest.json missing inspect entry")
  }
  let inspect_bytes = @fs.read_file("\{repo}/packages/wasm/dist/\{inspect_file}").binary()
  assert_manifest_size(
    inspect_expected_size,
    inspect_bytes.length(),
    "inspect (\{inspect_file})",
  )
  guard sha256_hex(inspect_bytes) == inspect_expected else {
    fail("Inspect SHA-256 mismatch for \{inspect_file}")
  }
  engine_shas[inspect_file] = inspect_expected
  engine_sizes["inspect"] = Json(inspect_bytes.length().to_double())
  guard obj.get("collaboration")
    is Some(
      {
        "file": String(collab_file),
        "sha256": String(collab_expected),
        "size": Number(collab_expected_size, ..),
        ..
      }
    ) else {
    fail("assets.manifest.json missing collaboration entry")
  }
  let collab_bytes = @fs.read_file("\{repo}/packages/wasm/dist/\{collab_file}").binary()
  assert_manifest_size(
    collab_expected_size,
    collab_bytes.length(),
    "collaboration (\{collab_file})",
  )
  guard sha256_hex(collab_bytes) == collab_expected else {
    fail("Collaboration SHA-256 mismatch for \{collab_file}")
  }
  engine_shas[collab_file] = collab_expected
  engine_sizes["collaboration"] = Json(collab_bytes.length().to_double())
  guard obj.get("importers") is Some(Object(importers)) else {
    fail("assets.manifest.json missing importers")
  }
  for family in ["odf", "xml-packages", "publication", "legacy", "iwork"] {
    guard importers.get(family)
      is Some(
        {
          "file": String(imp_file),
          "sha256": String(imp_expected),
          "size": Number(imp_expected_size, ..),
          ..
        }
      ) else {
      fail("assets.manifest.json missing importer entry: \{family}")
    }
    let imp_bytes = @fs.read_file("\{repo}/packages/wasm/dist/\{imp_file}").binary()
    assert_manifest_size(
      imp_expected_size,
      imp_bytes.length(),
      "importer \{family} (\{imp_file})",
    )
    guard sha256_hex(imp_bytes) == imp_expected else {
      fail("Importer SHA-256 mismatch for \{family} (\{imp_file})")
    }
    engine_shas[imp_file] = imp_expected
    engine_sizes["importer-" + family] = Json(imp_bytes.length().to_double())
  }
  let expected_js = "export const assetsManifest = Object.freeze(" +
    manifest_json.stringify() +
    ");\n"
  let summary : Json = {
    "version": sdk_version,
    "abi": sdk_abi,
    "enginesCount": 4,
    "importersCount": 5,
    "hasInspect": true,
    "hasCollaboration": true,
    "workersCount": 4,
    "fontsCount": font_files.length().to_double(),
    "bundledFontsManifestSha256": actual_fonts_manifest_sha,
    "engineSizes": Json(engine_sizes),
    "manifestPath": "packages/wasm/dist/assets.manifest.json",
  }
  (summary, engine_shas, worker_shas, font_shas, expected_js)
}

///|
async fn remove_tree(path : String) -> Unit {
  if @fs.exists(path) {
    @shell.Cmd("find", [path, "-depth", "-delete"]).output().check()
  }
}

///|
fn bare_package_name(spec : String) -> String {
  if spec.has_prefix("@") {
    match spec.find("/") {
      Some(s1) =>
        match spec[s1 + 1:].find("/") {
          Some(s2) => spec[:s1 + 1 + s2].to_owned()
          None => spec
        }
      None => spec
    }
  } else {
    match spec.find("/") {
      Some(s1) => spec[:s1].to_owned()
      None => spec
    }
  }
}

///|
fn is_declared_import(
  spec : String,
  self_pkg : String,
  deps : Map[String, Json],
  peers : Map[String, Json],
  optional : Map[String, Json],
) -> Bool {
  if spec.has_prefix("./") ||
    spec.has_prefix("../") ||
    spec.has_prefix("node:") ||
    spec == self_pkg ||
    spec.has_prefix(self_pkg + "/") {
    return true
  }
  let pkg = bare_package_name(spec)
  deps.contains(pkg) || peers.contains(pkg) || optional.contains(pkg)
}

///|
async fn audit_extracted_text(
  extract_dir : String,
  tarball_name : String,
  self_pkg : String,
  deps : Map[String, Json],
  peers : Map[String, Json],
  optional : Map[String, Json],
) -> Unit {
  let hits : Array[String] = []
  let undeclared : Array[String] = []
  @fs.walk(extract_dir, (dir, entries) => {
    for entry in entries {
      if entry.has_suffix(".js") ||
        entry.has_suffix(".mjs") ||
        entry.has_suffix(".cjs") ||
        entry.has_suffix(".ts") ||
        entry.has_suffix(".d.ts") ||
        entry.has_suffix(".json") ||
        entry.has_suffix(".map") ||
        entry.has_suffix(".css") ||
        entry.has_suffix(".txt") ||
        entry.has_suffix(".md") ||
        entry.has_suffix(".svelte") {
        let full = "\{dir}/\{entry}"
        let text = @fs.read_file(full).text()
        if has_forbidden_ref(text) is Some(token) {
          hits.push("\{full} (\{token})")
        }
        if entry.has_suffix(".js") ||
          entry.has_suffix(".mjs") ||
          entry.has_suffix(".cjs") ||
          entry.has_suffix(".d.ts") {
          for spec in extract_module_specifiers(text) {
            if !is_declared_import(spec, self_pkg, deps, peers, optional) {
              undeclared.push("\{full} -> \{spec}")
            }
          }
        }
      }
    }
  })
  if !hits.is_empty() {
    fail(
      "Forbidden reference inside packed \{tarball_name}: " + hits.join(", "),
    )
  }
  if !undeclared.is_empty() {
    fail(
      "Undeclared external import inside packed \{tarball_name}: " +
      undeclared.join(", "),
    )
  }
}

///|
async fn measure_unpacked_size(extract_dir : String) -> Int64 {
  let mut total : Int64 = 0L
  @fs.walk(
    extract_dir,
    (dir, entries) => {
      for entry in entries {
        let full = "\{dir}/\{entry}"
        if @fs.kind(full, follow_symlink=false) is Regular {
          let file = @fs.open(full, mode=ReadOnly)
          defer file.close()
          let sz = file.size()
          total += sz
        }
      }
    },
    max_concurrency=1,
  )
  total
}

///|
async fn try_restore_backup(
  run_root : String,
  backup_path : String,
  target_path : String,
  label : String,
) -> Bool {
  try {
    guard @fs.exists(backup_path) else {
      println("Preserved pack backup at \{run_root} (\{label} backup missing)")
      return false
    }
    guard !@fs.exists(target_path) else {
      println("Preserved pack backup at \{run_root} (\{label} target exists)")
      return false
    }
    @fs.rename(backup_path, target_path)
    true
  } catch {
    _ => {
      println("Preserved pack backup at \{run_root} (\{label} restore failed)")
      false
    }
  }
}

///|
async fn main {
  let repo = @fs.realpath(".")
  let (sdk_version, sdk_abi) = read_release_meta(repo)
  let (asset_summary, engine_shas, worker_shas, font_shas, expected_manifest_js) = verify_asset_manifest(
    repo, sdk_version, sdk_abi,
  )
  let p24_dir = "\{repo}/.temp/p24"
  if !@fs.exists(p24_dir) {
    @fs.mkdir(p24_dir, recursive=true)
  }
  let run_root = @shell.Cmd("mktemp", ["-d", "\{p24_dir}/.pack-run-XXXXXX"])
    .output()
    .stdout()
    .trim()
    .to_owned()
  guard !run_root.is_empty() && run_root.has_prefix(p24_dir) else {
    fail("Failed to allocate isolated pack staging directory under \{p24_dir}")
  }
  let tarballs_dir = "\{p24_dir}/tarballs"
  let staging_dir = "\{run_root}/tarballs.staging"
  let backup_dir = "\{run_root}/tarballs.prev"
  let extract_root = "\{run_root}/tarballs.extract"
  @fs.mkdir(staging_dir, recursive=true)
  @fs.mkdir(extract_root, recursive=true)
  let mut has_backup = false
  let mut restored_tarballs = true
  let mut restored_manifest = true
  let mut published = false
  defer @async.protect_from_cancel(() => {
    if !has_backup || published || (restored_tarballs && restored_manifest) {
      remove_tree(run_root)
    } else {
      println("Preserved pack backup at \{run_root}")
    }
  })

  let tarball_entries : Array[Json] = []
  let file_map : Map[String, Json] = Map([])
  for short_name in scoped_packages {
    let pkg_dir = "\{repo}/packages/\{short_name}"
    let source_pkg_json = @fs.read_file("\{pkg_dir}/package.json").json()
    let _ = audit_package_json(
      short_name,
      source_pkg_json,
      "packages/\{short_name}/package.json",
      sdk_version,
    )
    let pack = @shell.Cmd(
      "bun",
      ["pm", "pack", "--destination", staging_dir],
      cwd=pkg_dir,
    ).output()
    pack.check()
    let tarball_name = "wasmoffice-\{short_name}-\{sdk_version}.tgz"
    let tarball_path = "\{staging_dir}/\{tarball_name}"
    guard @fs.exists(tarball_path) else {
      fail("Expected packed archive missing: \{tarball_path}")
    }
    let listing_cmd = @shell.Cmd("tar", ["-tvzf", tarball_path]).output()
    listing_cmd.check()
    let files : Array[String] = []
    let file_set : Map[String, Bool] = Map([])
    for raw_line in listing_cmd.stdout().split("\n") {
      let line = raw_line.trim().to_owned()
      if line.is_empty() {
        continue
      }
      let mode_char = line.code_unit_at(0).to_int()
      guard mode_char == 45 || mode_char == 100 else {
        fail(
          "Disallowed archive entry type (link/device) in \{tarball_name}: \{line}",
        )
      }
      let pkg_idx = line.find("package/")
      guard pkg_idx is Some(idx) else {
        fail("Invalid archive entry in \{tarball_name}: \{line}")
      }
      let entry_path = line.clamped_view(start=idx).to_owned()
      guard !entry_path.contains("..") else {
        fail("Path traversal entry in \{tarball_name}: \{entry_path}")
      }
      guard !entry_path.contains("internal/") &&
        !entry_path.contains("test-lab/") &&
        !entry_path.contains("references/") &&
        !entry_path.contains("/Users/") &&
        !entry_path.contains("devtools") else {
        fail("Forbidden path in \{tarball_name}: \{entry_path}")
      }
      let rel = match entry_path.strip_prefix("package/") {
        Some(rest) => rest.to_owned()
        None => entry_path
      }
      if rel.is_empty() || rel == "./" {
        continue
      }
      guard !file_set.contains(rel) else {
        fail("Duplicate archive entry in \{tarball_name}: \{rel}")
      }
      files.push(rel)
      file_set[rel] = true
    }
    guard file_set.contains("dist/LICENSE") else {
      fail("\{tarball_name} missing dist/LICENSE")
    }
    guard file_set.contains("README.md") else {
      fail("\{tarball_name} missing README.md")
    }
    if packages_with_notice.contains(short_name) {
      guard file_set.contains("NOTICE") else {
        fail("\{tarball_name} missing NOTICE")
      }
    }
    if packages_with_unicode_license.contains(short_name) {
      guard file_set.contains("UNICODE-LICENSE") else {
        fail("\{tarball_name} missing UNICODE-LICENSE")
      }
    }

    let pkg_extract = "\{extract_root}/\{short_name}"
    @fs.mkdir(pkg_extract, recursive=true)
    @shell.Cmd("tar", ["-xzf", tarball_path, "-C", pkg_extract])
    .output()
    .check()
    let extracted_pkg = "\{pkg_extract}/package"
    let readme_text = @fs.read_file("\{extracted_pkg}/README.md").text()
    guard !readme_text.contains("](docs/") &&
      !readme_text.contains("](internal/") &&
      !readme_text.contains("](apps/") &&
      !readme_text.contains("src=\"apps/") else {
      fail(
        "\{tarball_name} README.md must use absolute URLs, not repo-relative links",
      )
    }
    let packed_pkg_text = @fs.read_file("\{extracted_pkg}/package.json").text()
    if has_forbidden_ref(packed_pkg_text) is Some(token) {
      fail(
        "Forbidden reference (\{token}) in packed package.json of \{tarball_name}",
      )
    }
    let packed_pkg_json = @json.parse(packed_pkg_text)
    let (deps, peers, optional, export_paths) = audit_package_json(
      short_name,
      packed_pkg_json,
      "\{tarball_name}:package/package.json",
      sdk_version,
    )
    for rel in export_paths {
      let matched = if rel.find("*") is Some(star) {
        let prefix = rel[:star]
        let suffix = rel[star + 1:]
        let mut hit = false
        for file, _ in file_set {
          if file.has_prefix(prefix) && file.has_suffix(suffix) {
            let mid_len = file.length() - prefix.length() - suffix.length()
            if mid_len > 0 {
              hit = true
              break
            }
          }
        }
        hit
      } else {
        file_set.contains(rel)
      }
      guard matched else {
        fail("\{tarball_name} export target missing from archive: \{rel}")
      }
    }
    audit_extracted_text(
      extracted_pkg,
      tarball_name,
      "@wasmoffice/" + short_name,
      deps,
      peers,
      optional,
    )

    if short_name == "wasm" {
      let packed_manifest_json_text = @fs.read_file(
        "\{extracted_pkg}/dist/assets.manifest.json",
      ).text()
      let packed_manifest_json = @json.parse(packed_manifest_json_text)
      let packed_expected_js = "export const assetsManifest = Object.freeze(" +
        packed_manifest_json.stringify() +
        ");\n"
      let packed_manifest_js = @fs.read_file(
        "\{extracted_pkg}/dist/assets.manifest.js",
      ).text()
      guard packed_manifest_js == packed_expected_js else {
        fail(
          "Packed assets.manifest.js does not match packed assets.manifest.json",
        )
      }
      guard packed_manifest_js == expected_manifest_js else {
        fail(
          "Packed assets.manifest does not match workspace assets.manifest.json",
        )
      }
      for file, expected in engine_shas {
        let actual = sha256_hex(
          @fs.read_file("\{extracted_pkg}/dist/\{file}").binary(),
        )
        guard actual == expected else {
          fail("Packed engine SHA-256 mismatch in \{tarball_name}: \{file}")
        }
      }
      for file, expected in font_shas {
        let actual = sha256_hex(
          @fs.read_file("\{extracted_pkg}/dist/\{file}").binary(),
        )
        guard actual == expected else {
          fail("Packed font SHA-256 mismatch in \{tarball_name}: \{file}")
        }
      }
    }
    if worker_shas.get(short_name) is Some(expected_worker) {
      let actual_worker = sha256_hex(
        @fs.read_file("\{extracted_pkg}/dist/worker/index.js").binary(),
      )
      guard actual_worker == expected_worker else {
        fail("Packed worker SHA-256 mismatch in \{tarball_name}")
      }
    }

    let unpacked_size = measure_unpacked_size(extracted_pkg)
    let bytes = @fs.read_file(tarball_path).binary()
    let sha = sha256_hex(bytes)
    let rel_tarball = "tarballs/\{tarball_name}"
    let pkg_name = "@wasmoffice/" + short_name
    file_map[pkg_name] = Json("file:./" + rel_tarball)
    tarball_entries.push({
      "name": short_name,
      "package": pkg_name,
      "version": sdk_version,
      "tarball": rel_tarball,
      "sha256": sha,
      "size": bytes.length().to_double(),
      "unpackedSize": unpacked_size.to_double(),
      "filesCount": files.length().to_double(),
      "dependencies": Json(deps),
      "peerDependencies": Json(peers),
    })
  }
  remove_tree(extract_root)

  let node_mapping : Map[String, Json] = Map([])
  for name in ["wasm", "fonts", "web-core", "docx", "xlsx", "pptx", "pdf", "node"] {
    let key = "@wasmoffice/" + name
    if file_map.get(key) is Some(val) {
      node_mapping[key] = val
    }
  }
  let react_mapping : Map[String, Json] = Map([])
  for name in ["wasm", "fonts", "web-core", "ui", "docx", "xlsx", "pptx", "pdf", "react"] {
    let key = "@wasmoffice/" + name
    if file_map.get(key) is Some(val) {
      react_mapping[key] = val
    }
  }
  let manifest : Json = {
    "version": sdk_version,
    "abi": sdk_abi,
    "status": "local-tarball-only",
    "publishedRegistryAvailable": false,
    "tarballs": Json(tarball_entries),
    "assets": asset_summary,
    "installMappings": {
      "node": {
        "dependencies": { "@wasmoffice/node": file_map["@wasmoffice/node"] },
        "overrides": Json(node_mapping),
        "peerDependencies": {},
        "notes": "Requires Node.js >=24.0.0 ESM. No React, DOM, browser Worker, or devtools required.",
      },
      "react": {
        "dependencies": {
          "@wasmoffice/react": file_map["@wasmoffice/react"],
          "@wasmoffice/ui": file_map["@wasmoffice/ui"],
          "@wasmoffice/wasm": file_map["@wasmoffice/wasm"],
          "react": "^19.0.0",
          "react-dom": "^19.0.0",
        },
        "overrides": Json(react_mapping),
        "peerDependencies": {
          "@wasmoffice/ui": sdk_version,
          "react": "^19.0.0",
          "react-dom": "^19.0.0",
        },
        "notes": "Run `wasmoffice-assets copy --out public/wasmoffice` to serve verified static assets locally.",
      },
    },
  }
  let manifest_path = "\{p24_dir}/tarballs-manifest.json"
  let manifest_tmp = "\{run_root}/tarballs-manifest.json.tmp"
  let manifest_backup = "\{run_root}/tarballs-manifest.json.prev"
  let lock_dir = "\{p24_dir}/.pack.lock"
  @fs.write_file(manifest_tmp, manifest.stringify(indent=2) + "\n")

  // Serialize publish swap across concurrent pack runs using atomic mkdir lock.
  let lock_cmd = @shell.Cmd("mkdir", [lock_dir]).output()
  lock_cmd.check() catch {
    _ => fail("Another pack-sdk publish is in progress (lock: \{lock_dir})")
  }
  defer @async.protect_from_cancel(() => remove_tree(lock_dir))

  // Swap tarballs_dir and tarballs-manifest.json together with rollback on failure.
  let had_tarballs = @fs.exists(tarballs_dir)
  let had_manifest = @fs.exists(manifest_path)
  if had_tarballs {
    has_backup = true
    restored_tarballs = false
    @fs.rename(tarballs_dir, backup_dir)
  }
  errdefer @async.protect_from_cancel(() => {
    if had_tarballs {
      restored_tarballs = try_restore_backup(
        run_root, backup_dir, tarballs_dir, "tarballs",
      )
    }
  })
  if had_manifest {
    has_backup = true
    restored_manifest = false
    @fs.rename(manifest_path, manifest_backup)
  }
  errdefer @async.protect_from_cancel(() => {
    if had_manifest {
      restored_manifest = try_restore_backup(
        run_root, manifest_backup, manifest_path, "manifest",
      )
    }
  })
  @fs.rename(staging_dir, tarballs_dir)
  errdefer @async.protect_from_cancel(() => {
    try {
      if @fs.exists(tarballs_dir) && !@fs.exists(staging_dir) {
        @fs.rename(tarballs_dir, staging_dir)
      } else if !@fs.exists(staging_dir) {
        has_backup = true
        restored_tarballs = false
        println("Preserved pack staging at \{run_root} (staging missing)")
      }
    } catch {
      _ => {
        has_backup = true
        restored_tarballs = false
        println(
          "Preserved pack staging at \{run_root} (tarballs rollback failed)",
        )
      }
    }
  })
  @fs.rename(manifest_tmp, manifest_path)
  published = true
  println(
    "Packed \{tarball_entries.length()} verified archives (v\{sdk_version}, ABI \{sdk_abi}) to .temp/p24/tarballs",
  )
}
