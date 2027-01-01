///|
let max_manifest_string_len : Int32 = 1024

///|
let max_manifest_path_len : Int32 = 512

///|
let max_manifest_array_len : Int32 = 256

///|
let max_coverage_bytes : Int32 = 1024

///|
let max_coverage_b64_len : Int32 = 2048

///|
#derive(Eq, Debug)
pub(all) enum FontFileFormat {
  Ttf
  Otf
  Ttc
  Otc
  Woff2
}

///|
#derive(Eq, Debug)
pub(all) struct ManifestFile {
  file_id : String
  file : String
  bytes : Int32
  format : FontFileFormat
  file_sha256 : String
  sfnt_sha256 : String?
  woff2_decoder : String?
  license : String?
  attribution_url : String?
}

///|
#derive(Eq, Debug)
pub(all) struct AxisRange {
  tag : String
  min : Double
  default_value : Double
  max : Double
}

///|
#derive(Eq, Debug)
pub(all) struct CoverageBlocks {
  encoding : String
  byte_len : Int32
  bits : Bytes
}

///|
#derive(Eq, Debug)
pub(all) struct ManifestFace {
  face_id : String
  file_id : String
  face_index : Int32
  families : Array[String]
  localized_families : Map[String, String]
  metric_equivalents : Array[String]
  weight : Int32
  stretch : Double
  italic : Bool
  oblique_angle : Double
  axes : Array[AxisRange]
  generic : GenericFamily
  color_kind : ColorKind
  scripts : Array[String]
  coverage_blocks : CoverageBlocks?
  os2_version : Int32?
  fs_type_raw : Int32?
  unicode_version : String?
}

///|
#derive(Eq, Debug)
pub(all) struct ParsedManifest {
  source_key : String
  source_kind : SourceKind
  pack_id : String
  version : String
  unicode_version : String?
  notice_file : String?
  files : Array[ManifestFile]
  faces : Array[ManifestFace]
}

///|
pub fn compute_source_key(
  trusted_config_id : String,
  pack_id : String,
  manifest_digest : String,
) -> String {
  sha256_hex(
    @utf8.encode(trusted_config_id + "\n" + pack_id + "\n" + manifest_digest),
  )
}

///|
pub fn coverage_has_block(bits : Bytes, block_index : Int32) -> Bool {
  if block_index < 0 {
    return false
  }
  let byte_idx = block_index / 8
  let bit_idx = block_index % 8
  if byte_idx >= bits.length() {
    return false
  }
  (bits[byte_idx].to_int() & (1 << bit_idx)) != 0
}

///|
fn ascii_lower(s : String) -> String {
  let sb = StringBuilder(capacity=s.length())
  for i in 0..<s.length() {
    let cu = s.code_unit_at(i).to_int()
    if cu >= 0x41 && cu <= 0x5A {
      sb.write_char((cu + 32).unsafe_to_char())
    } else {
      sb.write_char(cu.unsafe_to_char())
    }
  }
  sb.to_string()
}

///|
fn is_ascii_alpha(cu : Int32) -> Bool {
  (cu >= 0x41 && cu <= 0x5A) || (cu >= 0x61 && cu <= 0x7A)
}

///|
fn is_ascii_digit(cu : Int32) -> Bool {
  cu >= 0x30 && cu <= 0x39
}

///|
fn is_scheme_char(cu : Int32) -> Bool {
  is_ascii_alpha(cu) ||
  is_ascii_digit(cu) ||
  cu == 0x2B ||
  cu == 0x2D ||
  cu == 0x2E
}

///|
fn has_url_scheme(s : String) -> Bool {
  if s.contains("://") {
    return true
  }
  if s.length() == 0 || !is_ascii_alpha(s.code_unit_at(0).to_int()) {
    return false
  }
  for i in 1..<s.length() {
    let cu = s.code_unit_at(i).to_int()
    if cu == 0x3A {
      return true
    }
    if cu == 0x2F {
      return false
    }
    if !is_scheme_char(cu) {
      return false
    }
  }
  false
}

///|
fn is_lower_hex_64(s : String) -> Bool {
  if s.length() != 64 {
    return false
  }
  for i in 0..<64 {
    let cu = s.code_unit_at(i).to_int()
    if !is_ascii_digit(cu) && !(cu >= 0x61 && cu <= 0x66) {
      return false
    }
  }
  true
}

///|
fn invalid_manifest(code : String, message : String) -> @base.CoreError {
  @base.InvalidTarget(reason="\{code}: \{message}")
}

///|
fn validate_manifest_rel_path(
  raw : String,
  field : String,
) -> String raise @base.CoreError {
  if raw.is_empty() || raw.length() > max_manifest_path_len {
    raise invalid_manifest(
      "manifest-invalid-path",
      "Invalid path length for \{field}",
    )
  }
  let first = raw.code_unit_at(0).to_int()
  if first == 0x2F || first == 0x5C {
    raise invalid_manifest(
      "manifest-invalid-path",
      "Absolute path forbidden in \{field}",
    )
  }
  if has_url_scheme(raw) {
    raise invalid_manifest(
      "manifest-invalid-path",
      "URL scheme forbidden in \{field}",
    )
  }
  for i in 0..<raw.length() {
    let cu = raw.code_unit_at(i).to_int()
    if cu < 0x20 || cu == 0x7F || cu == 0x5C || cu == 0x3F || cu == 0x23 {
      raise invalid_manifest(
        "manifest-invalid-path",
        "Forbidden character in path \{field}",
      )
    }
  }
  let lowered = ascii_lower(raw)
  if lowered.contains("%2e") ||
    lowered.contains("%2f") ||
    lowered.contains("%5c") ||
    lowered.contains("%00") {
    raise invalid_manifest(
      "manifest-invalid-path",
      "Encoded path traversal or separator forbidden in \{field}",
    )
  }
  let normalized : Array[String] = []
  for seg in raw.split("/") {
    let part = seg.to_owned()
    if part.is_empty() || part == "." || part == ".." {
      raise invalid_manifest(
        "manifest-invalid-path",
        "Invalid path segment in \{field}",
      )
    }
    normalized.push(part)
  }
  normalized.join("/")
}

///|
fn expect_object(
  json : Json,
  field : String,
) -> Map[String, Json] raise @base.CoreError {
  match json {
    Object(map) => map
    _ =>
      raise invalid_manifest(
        "manifest-invalid-type",
        "Expected object for \{field}",
      )
  }
}

///|
fn forbid_trust_field(
  obj : Map[String, Json],
  context : String,
) -> Unit raise @base.CoreError {
  if obj.contains("trust") {
    raise invalid_manifest(
      "manifest-forbidden-trust",
      "Self-declared trust is forbidden in \{context}",
    )
  }
}

///|
fn expect_string(
  obj : Map[String, Json],
  key : String,
  max_len~ : Int32 = max_manifest_string_len,
  allow_empty~ : Bool = false,
) -> String raise @base.CoreError {
  match obj.get(key) {
    Some(String(s)) => {
      if s.length() > max_len {
        raise @base.BudgetExceeded(
          kind="manifest-\{key}",
          actual=s.length(),
          limit=max_len,
        )
      }
      if !allow_empty && s.is_empty() {
        raise invalid_manifest(
          "manifest-missing-field",
          "Empty string for \{key}",
        )
      }
      s
    }
    _ =>
      raise invalid_manifest(
        "manifest-missing-field",
        "Expected string for \{key}",
      )
  }
}

///|
fn optional_string(
  obj : Map[String, Json],
  key : String,
  max_len~ : Int32 = max_manifest_string_len,
) -> String? raise @base.CoreError {
  match obj.get(key) {
    None | Some(Null) => None
    Some(String(s)) => {
      if s.is_empty() || s.length() > max_len {
        raise invalid_manifest(
          "manifest-invalid-field",
          "Invalid string for \{key}",
        )
      }
      Some(s)
    }
    _ =>
      raise invalid_manifest(
        "manifest-invalid-type",
        "Expected string for \{key}",
      )
  }
}

///|
fn expect_int(
  obj : Map[String, Json],
  key : String,
) -> Int32 raise @base.CoreError {
  match obj.get(key) {
    Some(Number(n, ..)) => json_number_to_int(n, key)
    _ =>
      raise invalid_manifest(
        "manifest-missing-field",
        "Expected integer for \{key}",
      )
  }
}

///|
fn optional_int(
  obj : Map[String, Json],
  key : String,
) -> Int32? raise @base.CoreError {
  match obj.get(key) {
    None | Some(Null) => None
    Some(Number(n, ..)) => Some(json_number_to_int(n, key))
    _ =>
      raise invalid_manifest(
        "manifest-invalid-type",
        "Expected integer for \{key}",
      )
  }
}

///|
fn json_number_to_int(n : Double, key : String) -> Int32 raise @base.CoreError {
  if n.is_nan() || n.is_inf() {
    raise invalid_manifest(
      "manifest-invalid-number",
      "Non-finite number for \{key}",
    )
  }
  let i = n.to_int()
  if i.to_double() != n {
    raise invalid_manifest(
      "manifest-invalid-number",
      "Expected integer for \{key}",
    )
  }
  i
}

///|
fn json_number_to_finite(
  n : Double,
  key : String,
) -> Double raise @base.CoreError {
  if n.is_nan() || n.is_inf() {
    raise invalid_manifest(
      "manifest-invalid-number",
      "Non-finite number for \{key}",
    )
  }
  n
}

///|
fn optional_double(
  obj : Map[String, Json],
  key : String,
  default_value : Double,
) -> Double raise @base.CoreError {
  match obj.get(key) {
    None | Some(Null) => default_value
    Some(Number(n, ..)) => json_number_to_finite(n, key)
    _ =>
      raise invalid_manifest(
        "manifest-invalid-type",
        "Expected number for \{key}",
      )
  }
}

///|
fn optional_bool(
  obj : Map[String, Json],
  key : String,
  default_value : Bool,
) -> Bool raise @base.CoreError {
  match obj.get(key) {
    None | Some(Null) => default_value
    Some(True) => true
    Some(False) => false
    _ =>
      raise invalid_manifest(
        "manifest-invalid-type",
        "Expected boolean for \{key}",
      )
  }
}

///|
fn parse_string_array(
  obj : Map[String, Json],
  key : String,
) -> Array[String] raise @base.CoreError {
  match obj.get(key) {
    None | Some(Null) => []
    Some(Array(items)) => {
      if items.length() > max_manifest_array_len {
        raise @base.BudgetExceeded(
          kind="manifest-\{key}",
          actual=items.length(),
          limit=max_manifest_array_len,
        )
      }
      let out : Array[String] = []
      for item in items {
        match item {
          String(s) => {
            if s.is_empty() || s.length() > max_manifest_string_len {
              raise invalid_manifest(
                "manifest-invalid-field",
                "Invalid string entry in \{key}",
              )
            }
            out.push(s)
          }
          _ =>
            raise invalid_manifest(
              "manifest-invalid-type",
              "Expected string entry in \{key}",
            )
        }
      }
      out
    }
    _ =>
      raise invalid_manifest(
        "manifest-invalid-type",
        "Expected array for \{key}",
      )
  }
}

///|
fn parse_localized_families(
  obj : Map[String, Json],
) -> Map[String, String] raise @base.CoreError {
  let out : Map[String, String] = Map([])
  match obj.get("localizedFamilies") {
    None | Some(Null) => out
    Some(Object(map)) => {
      if map.length() > max_manifest_array_len {
        raise @base.BudgetExceeded(
          kind="manifest-localizedFamilies",
          actual=map.length(),
          limit=max_manifest_array_len,
        )
      }
      for k, v in map {
        if k.is_empty() || k.length() > 64 {
          raise invalid_manifest(
            "manifest-invalid-field", "Invalid locale key in localizedFamilies",
          )
        }
        match v {
          String(s) => {
            if s.is_empty() || s.length() > max_manifest_string_len {
              raise invalid_manifest(
                "manifest-invalid-field", "Invalid localized family value",
              )
            }
            out[k] = s
          }
          _ =>
            raise invalid_manifest(
              "manifest-invalid-type", "Expected string value in localizedFamilies",
            )
        }
      }
      out
    }
    _ =>
      raise invalid_manifest(
        "manifest-invalid-type", "Expected object for localizedFamilies",
      )
  }
}

///|
fn parse_file_format(raw : String) -> FontFileFormat raise @base.CoreError {
  match raw {
    "ttf" => Ttf
    "otf" => Otf
    "ttc" => Ttc
    "otc" => Otc
    "woff2" => Woff2
    _ =>
      raise invalid_manifest(
        "manifest-invalid-format",
        "Unsupported format: \{raw}",
      )
  }
}

///|
fn parse_generic_family(raw : String) -> GenericFamily raise @base.CoreError {
  match raw {
    "sans-serif" => SansSerif
    "serif" => Serif
    "monospace" => Monospace
    "cjk" => Cjk
    "math" => Math
    "emoji" => Emoji
    "symbol" => Symbol
    "unknown" => Unknown
    _ =>
      raise invalid_manifest(
        "manifest-invalid-generic",
        "Unsupported generic family: \{raw}",
      )
  }
}

///|
fn parse_color_kind(raw : String) -> ColorKind raise @base.CoreError {
  match raw {
    "none" => None
    "colr-v0" => ColrV0
    "colr-v1" => ColrV1
    "sbix" => Sbix
    "cbdt" => Cbdt
    _ =>
      raise invalid_manifest(
        "manifest-invalid-color",
        "Unsupported colorKind: \{raw}",
      )
  }
}

///|
fn parse_axes(
  obj : Map[String, Json],
) -> Array[AxisRange] raise @base.CoreError {
  let out : Array[AxisRange] = []
  match obj.get("axes") {
    None | Some(Null) => out
    Some(Object(map)) => {
      if map.length() > 64 {
        raise @base.BudgetExceeded(
          kind="manifest-axes",
          actual=map.length(),
          limit=64,
        )
      }
      for tag, v in map {
        if tag.length() != 4 {
          raise invalid_manifest(
            "manifest-invalid-axis",
            "Axis tag must be 4 characters: \{tag}",
          )
        }
        match v {
          Array([Number(min_n, ..), Number(def_n, ..), Number(max_n, ..)]) => {
            let min = json_number_to_finite(min_n, "axes.\{tag}[0]")
            let default_value = json_number_to_finite(def_n, "axes.\{tag}[1]")
            let max = json_number_to_finite(max_n, "axes.\{tag}[2]")
            if !(min <= default_value && default_value <= max) {
              raise invalid_manifest(
                "manifest-invalid-axis",
                "Axis range must satisfy min <= default <= max for \{tag}",
              )
            }
            out.push({ tag, min, default_value, max, })
          }
          _ =>
            raise invalid_manifest(
              "manifest-invalid-axis",
              "Axis range must be [min, default, max] for \{tag}",
            )
        }
      }
      out
    }
    _ =>
      raise invalid_manifest(
        "manifest-invalid-type", "Expected object for axes",
      )
  }
}

///|
fn parse_coverage_blocks(
  obj : Map[String, Json],
) -> CoverageBlocks? raise @base.CoreError {
  match obj.get("coverageBlocks") {
    None | Some(Null) => None
    Some(json) => {
      let cov = expect_object(json, "coverageBlocks")
      let encoding = expect_string(cov, "encoding")
      if encoding != "unicode-blocks-bitset-v1" {
        raise invalid_manifest(
          "manifest-invalid-coverage",
          "Unsupported coverageBlocks encoding: \{encoding}",
        )
      }
      let byte_len = expect_int(cov, "bytes")
      if byte_len <= 0 || byte_len > max_coverage_bytes {
        raise invalid_manifest(
          "manifest-invalid-coverage", "Invalid coverageBlocks byte length",
        )
      }
      let data = expect_string(cov, "data", max_len=max_coverage_b64_len)
      let bits = @base64.decode(data[:]) catch {
        _ =>
          raise invalid_manifest(
            "manifest-invalid-coverage", "Malformed base64 in coverageBlocks.data",
          )
      }
      if bits.length() != byte_len {
        raise invalid_manifest(
          "manifest-invalid-coverage", "coverageBlocks byte length mismatch",
        )
      }
      Some({ encoding, byte_len, bits, })
    }
  }
}

///|
pub fn parse_fonts_manifest(
  json_text : String,
  trusted_config_id : String,
  source_kind : SourceKind,
  manifest_digest : String,
  budget : FontBudget,
) -> ParsedManifest raise @base.CoreError {
  if trusted_config_id.is_empty() || manifest_digest.is_empty() {
    raise invalid_manifest(
      "manifest-invalid-context", "trusted_config_id and manifest_digest must be non-empty",
    )
  }
  let parsed = @json.parse(json_text[:]) catch {
    _ =>
      raise invalid_manifest(
        "manifest-invalid-json", "Failed to parse manifest JSON",
      )
  }
  let root = expect_object(parsed, "root")
  forbid_trust_field(root, "root")
  let schema_version = expect_int(root, "schemaVersion")
  if schema_version != 1 {
    raise invalid_manifest(
      "manifest-unsupported-version",
      "Unsupported schemaVersion: \{schema_version}",
    )
  }
  let pack_id = expect_string(root, "packId")
  let version = expect_string(root, "version")
  let unicode_version = optional_string(root, "unicodeVersion", max_len=32)
  let notice_file : String? = match
    optional_string(root, "noticeFile", max_len=max_manifest_path_len) {
    None => None
    Some(p) => Some(validate_manifest_rel_path(p, "noticeFile"))
  }
  let raw_files = match root.get("files") {
    Some(Array(arr)) => arr
    _ =>
      raise invalid_manifest(
        "manifest-missing-field", "Expected array for files",
      )
  }
  if raw_files.length() > budget.max_catalog_faces {
    raise @base.BudgetExceeded(
      kind="manifest-files",
      actual=raw_files.length(),
      limit=budget.max_catalog_faces,
    )
  }
  let seen_file_ids : Map[String, Bool] = Map([])
  let seen_paths : Map[String, Bool] = Map([])
  let files : Array[ManifestFile] = []
  for item in raw_files {
    let fobj = expect_object(item, "files[]")
    forbid_trust_field(fobj, "files[]")
    let file_id = expect_string(fobj, "fileId")
    if seen_file_ids.contains(file_id) {
      raise invalid_manifest(
        "manifest-duplicate-file-id",
        "Duplicate fileId: \{file_id}",
      )
    }
    let file = validate_manifest_rel_path(
      expect_string(fobj, "file", max_len=max_manifest_path_len),
      "file",
    )
    if seen_paths.contains(file) {
      raise invalid_manifest(
        "manifest-duplicate-path",
        "Duplicate file path: \{file}",
      )
    }
    let bytes = expect_int(fobj, "bytes")
    if bytes <= 0 {
      raise invalid_manifest(
        "manifest-invalid-bytes",
        "File bytes must be > 0: \{file_id}",
      )
    }
    let format = parse_file_format(expect_string(fobj, "format", max_len=16))
    let file_sha256 = expect_string(fobj, "fileSha256", max_len=64)
    if !is_lower_hex_64(file_sha256) {
      raise invalid_manifest(
        "manifest-invalid-sha256",
        "Invalid fileSha256 for \{file_id}",
      )
    }
    let sfnt_sha256 = optional_string(fobj, "sfntSha256", max_len=64)
    if sfnt_sha256 is Some(h) && !is_lower_hex_64(h) {
      raise invalid_manifest(
        "manifest-invalid-sha256",
        "Invalid sfntSha256 for \{file_id}",
      )
    }
    let woff2_decoder = optional_string(fobj, "woff2Decoder", max_len=128)
    let license = optional_string(fobj, "license", max_len=128)
    let attribution_url = optional_string(fobj, "attributionUrl", max_len=512)
    seen_file_ids[file_id] = true
    seen_paths[file] = true
    files.push({
      file_id,
      file,
      bytes,
      format,
      file_sha256,
      sfnt_sha256,
      woff2_decoder,
      license,
      attribution_url,
    })
  }
  let raw_faces = match root.get("faces") {
    Some(Array(arr)) => arr
    _ =>
      raise invalid_manifest(
        "manifest-missing-field", "Expected array for faces",
      )
  }
  if raw_faces.length() > budget.max_catalog_faces {
    raise @base.BudgetExceeded(
      kind="manifest-faces",
      actual=raw_faces.length(),
      limit=budget.max_catalog_faces,
    )
  }
  let seen_face_ids : Map[String, Bool] = Map([])
  let seen_file_face : Map[String, Bool] = Map([])
  let faces : Array[ManifestFace] = []
  for item in raw_faces {
    let fobj = expect_object(item, "faces[]")
    forbid_trust_field(fobj, "faces[]")
    let face_id = expect_string(fobj, "faceId")
    if seen_face_ids.contains(face_id) {
      raise invalid_manifest(
        "manifest-duplicate-face-id",
        "Duplicate faceId: \{face_id}",
      )
    }
    let file_id = expect_string(fobj, "fileId")
    if !seen_file_ids.contains(file_id) {
      raise invalid_manifest(
        "manifest-unknown-file-id",
        "Unknown fileId: \{file_id}",
      )
    }
    let face_index = match optional_int(fobj, "faceIndex") {
      None => 0
      Some(idx) => idx
    }
    if face_index < 0 {
      raise invalid_manifest(
        "manifest-invalid-face-index",
        "faceIndex must be >= 0 for \{face_id}",
      )
    }
    let pair_key = file_id + "\u0000" + face_index.to_string()
    if seen_file_face.contains(pair_key) {
      raise invalid_manifest(
        "manifest-duplicate-face-index",
        "Duplicate (fileId, faceIndex) for \{face_id}",
      )
    }
    let families = parse_string_array(fobj, "families")
    if families.is_empty() {
      raise invalid_manifest(
        "manifest-missing-field",
        "families must be non-empty for \{face_id}",
      )
    }
    let localized_families = parse_localized_families(fobj)
    let metric_equivalents = parse_string_array(fobj, "metricEquivalents")
    let weight = match optional_int(fobj, "weight") {
      None => 400
      Some(w) => w
    }
    if weight < 1 || weight > 1000 {
      raise invalid_manifest(
        "manifest-invalid-weight",
        "weight must be in 1..1000 for \{face_id}",
      )
    }
    let stretch = optional_double(fobj, "stretch", 100.0)
    if stretch <= 0.0 {
      raise invalid_manifest(
        "manifest-invalid-stretch",
        "stretch must be > 0 for \{face_id}",
      )
    }
    let italic = optional_bool(fobj, "italic", false)
    let oblique_angle = optional_double(fobj, "obliqueAngle", 0.0)
    let axes = parse_axes(fobj)
    let generic = match optional_string(fobj, "generic", max_len=32) {
      None => Unknown
      Some(g) => parse_generic_family(g)
    }
    let color_kind : ColorKind = match
      optional_string(fobj, "colorKind", max_len=32) {
      None => None
      Some(c) => parse_color_kind(c)
    }
    let scripts = parse_string_array(fobj, "scripts")
    let coverage_blocks = parse_coverage_blocks(fobj)
    let os2_version = optional_int(fobj, "os2Version")
    let fs_type_raw = optional_int(fobj, "fsTypeRaw")
    let face_unicode : String? = match
      optional_string(fobj, "unicodeVersion", max_len=32) {
      None => unicode_version
      Some(u) => Some(u)
    }
    seen_face_ids[face_id] = true
    seen_file_face[pair_key] = true
    faces.push({
      face_id,
      file_id,
      face_index,
      families,
      localized_families,
      metric_equivalents,
      weight,
      stretch,
      italic,
      oblique_angle,
      axes,
      generic,
      color_kind,
      scripts,
      coverage_blocks,
      os2_version,
      fs_type_raw,
      unicode_version: face_unicode,
    })
  }
  {
    source_key: compute_source_key(trusted_config_id, pack_id, manifest_digest),
    source_kind,
    pack_id,
    version,
    unicode_version,
    notice_file,
    files,
    faces,
  }
}
