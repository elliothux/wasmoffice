///|
fn TextProbe::invalidate_font_caches(self : TextProbe) -> Unit {
  self.paragraphs.clear()
  self.paragraph_versions.clear()
  self.text_units = 0
  self.pagination = None
  self.section_pagination.clear()
  self.measured_shape = None
  self.linked_frames.clear()
}

///|
fn parse_source_kind(raw : String) -> @fonts.SourceKind raise @failure.Failure {
  match raw {
    "embedded" => @fonts.Embedded
    "system" => @fonts.System
    "official-pack" => @fonts.OfficialPack
    "http-pack" => @fonts.HttpPack
    "local-pack" => @fonts.LocalPack
    "dsh-host" => @fonts.DshHost
    "browser-local" => @fonts.BrowserLocal
    _ =>
      @failure.reject(
        "manifest-invalid-kind",
        "Unknown font source kind: " + raw,
      )
  }
}

///|
fn trust_rank(level : @fonts.TrustLevel) -> Int32 {
  match level {
    Unverified => 0
    LocalTrusted => 1
    Verified => 2
  }
}

///|
fn trust_level_for(
  kind : @fonts.SourceKind,
  requested : String?,
) -> @fonts.TrustLevel raise @failure.Failure {
  let ceiling : @fonts.TrustLevel = match kind {
    OfficialPack => @fonts.Verified
    Embedded | System | LocalPack | DshHost => @fonts.LocalTrusted
    HttpPack | BrowserLocal => @fonts.Unverified
  }
  match requested {
    None | Some("") => ceiling
    Some(raw) => {
      let claimed : @fonts.TrustLevel = match raw {
        "verified" => @fonts.Verified
        "local-trusted" => @fonts.LocalTrusted
        "unverified" => @fonts.Unverified
        _ =>
          @failure.reject(
            "manifest-invalid-trust",
            "Unknown trust level: " + raw,
          )
      }
      if trust_rank(claimed) > trust_rank(ceiling) {
        @failure.reject(
          "manifest-forbidden-trust",
          "Source kind cannot declare elevated trust level: " + raw,
        )
      }
      claimed
    }
  }
}

///|
fn parse_opt_int_field(
  obj : Map[String, Json],
  key : String,
  fallback : Int32,
) -> Int32 raise @failure.Failure {
  match obj.get(key) {
    None | Some(Null) => fallback
    Some(Number(v, ..)) if v >= 1.0 &&
      v <= 2147483647.0 &&
      v == v.to_int().to_double() => v.to_int()
    _ =>
      @failure.reject(
        "invalid-operation",
        "Expected positive integer for budget." + key,
      )
  }
}

///|
fn parse_opt_bool_field(
  obj : Map[String, Json],
  key : String,
  fallback : Bool,
) -> Bool raise @failure.Failure {
  match obj.get(key) {
    None | Some(Null) => fallback
    Some(True) => true
    Some(False) => false
    _ => @failure.reject("invalid-operation", "Expected boolean for " + key)
  }
}

///|
fn parse_opt_string_array(
  obj : Map[String, Json],
  key : String,
) -> Array[String]? raise @failure.Failure {
  match obj.get(key) {
    None | Some(Null) => None
    Some(Array(items)) => {
      guard items.length() <= 256 else {
        @failure.reject("limit-exceeded", "Policy array exceeds budget: " + key)
      }
      let out : Array[String] = []
      for item in items {
        guard item is String(s) && s.length() <= 256 else {
          @failure.reject(
            "invalid-operation",
            "Expected bounded string in " + key,
          )
        }
        out.push(s)
      }
      Some(out)
    }
    _ => @failure.reject("invalid-operation", "Expected array for " + key)
  }
}

///|
fn parse_budget_json(
  value : Json,
  base : @fonts.FontBudget,
) -> @fonts.FontBudget raise @failure.Failure {
  guard value is Object(obj) else {
    @failure.reject("invalid-operation", "Expected object for font budget")
  }
  {
    max_active_faces_per_doc: parse_opt_int_field(
      obj,
      "maxActiveFacesPerDoc",
      base.max_active_faces_per_doc,
    ),
    max_resident_bytes: parse_opt_int_field(
      obj,
      "maxResidentBytes",
      base.max_resident_bytes,
    ),
    max_single_file_bytes: parse_opt_int_field(
      obj,
      "maxSingleFileBytes",
      base.max_single_file_bytes,
    ),
    max_decompressed_woff2_bytes: parse_opt_int_field(
      obj,
      "maxDecompressedWoff2Bytes",
      base.max_decompressed_woff2_bytes,
    ),
    max_in_flight_decode_bytes: parse_opt_int_field(
      obj,
      "maxInFlightDecodeBytes",
      base.max_in_flight_decode_bytes,
    ),
    max_catalog_faces: parse_opt_int_field(
      obj,
      "maxCatalogFaces",
      base.max_catalog_faces,
    ),
    max_bitmap_pixels: parse_opt_int_field(
      obj,
      "maxBitmapPixels",
      base.max_bitmap_pixels,
    ),
    max_bitmap_batch_bytes: parse_opt_int_field(
      obj,
      "maxBitmapBatchBytes",
      base.max_bitmap_batch_bytes,
    ),
    max_concurrent_fetches: parse_opt_int_field(
      obj,
      "maxConcurrentFetches",
      base.max_concurrent_fetches,
    ),
    max_fetch_rounds_per_stage: parse_opt_int_field(
      obj,
      "maxFetchRoundsPerStage",
      base.max_fetch_rounds_per_stage,
    ),
  }
}

///|
fn parse_policy_json(
  policy_json : String,
  base_policy : @fonts.FontPolicy,
  base_budget : @fonts.FontBudget,
) -> (@fonts.FontPolicy, @fonts.FontBudget?) raise @failure.Failure {
  let parsed = @json.parse(policy_json[:]) catch {
    _ => @failure.reject("invalid-operation", "Invalid font policy JSON")
  }
  guard parsed is Object(obj) else {
    @failure.reject("invalid-operation", "Font policy must be a JSON object")
  }
  let mode : @fonts.FontMode = match obj.get("mode") {
    None | Some(Null) => base_policy.mode
    Some(String("interactive")) => @fonts.Interactive
    Some(String("strict")) => @fonts.Strict
    Some(String(other)) =>
      @failure.reject("invalid-operation", "Unknown font mode: " + other)
    _ => @failure.reject("invalid-operation", "Expected string for mode")
  }
  let allow_synthetic_bold = parse_opt_bool_field(
    obj,
    "allowSyntheticBold",
    base_policy.allow_synthetic_bold,
  )
  let allow_metric_equivalents = parse_opt_bool_field(
    obj,
    "allowMetricEquivalents",
    parse_opt_bool_field(
      obj,
      "allowFallback",
      base_policy.allow_metric_equivalents,
    ),
  )
  let aliases = base_policy.aliases.copy()
  match obj.get("aliases") {
    None | Some(Null) => ()
    Some(Object(map)) => {
      guard map.length() <= 256 else {
        @failure.reject("limit-exceeded", "Policy aliases exceed budget")
      }
      for key, value in map {
        guard value is Array(targets) && key.length() <= 256 else {
          @failure.reject("invalid-operation", "Invalid alias entry: " + key)
        }
        let list : Array[String] = []
        for target in targets {
          guard target is String(s) && s.length() <= 256 else {
            @failure.reject("invalid-operation", "Invalid alias target")
          }
          list.push(s)
        }
        aliases[key] = list
      }
    }
    _ => @failure.reject("invalid-operation", "Expected object for aliases")
  }
  let strict_allowed_aliases = match
    parse_opt_string_array(obj, "allowedAliases") {
    Some(list) => list
    None =>
      parse_opt_string_array(obj, "strictAllowedAliases").unwrap_or(
        base_policy.strict_allowed_aliases,
      )
  }
  let policy : @fonts.FontPolicy = {
    mode,
    allow_synthetic_bold,
    allow_metric_equivalents,
    aliases,
    default_sans: parse_opt_string_array(obj, "defaultSans").unwrap_or(
      base_policy.default_sans,
    ),
    default_serif: parse_opt_string_array(obj, "defaultSerif").unwrap_or(
      base_policy.default_serif,
    ),
    default_mono: parse_opt_string_array(obj, "defaultMono").unwrap_or(
      base_policy.default_mono,
    ),
    default_cjk: parse_opt_string_array(obj, "defaultCjk").unwrap_or(
      base_policy.default_cjk,
    ),
    default_math: parse_opt_string_array(obj, "defaultMath").unwrap_or(
      base_policy.default_math,
    ),
    default_emoji: parse_opt_string_array(obj, "defaultEmoji").unwrap_or(
      base_policy.default_emoji,
    ),
    strict_allowed_aliases,
    strict_allowed_metric_equivalents: parse_opt_string_array(
      obj, "strictAllowedMetricEquivalents",
    ).unwrap_or(base_policy.strict_allowed_metric_equivalents),
    strict_allowed_synthetic_bold: parse_opt_string_array(
      obj, "strictAllowedSyntheticBold",
    ).unwrap_or(base_policy.strict_allowed_synthetic_bold),
  }
  let budget : @fonts.FontBudget? = match obj.get("budget") {
    None | Some(Null) => None
    Some(value) => Some(parse_budget_json(value, base_budget))
  }
  (policy, budget)
}

///|
fn catalog_face_identity(source_key : String, face_id : String) -> String {
  let combined = source_key + ":" + face_id
  if combined.length() <= 256 {
    combined
  } else {
    @fonts.sha256_hex(@utf8.encode(source_key + "\n" + face_id))
  }
}

///|
fn infer_generic_family(
  family : String,
  policy : @fonts.FontPolicy,
) -> @fonts.GenericFamily {
  let norm = @fonts.normalize_family_name(family)
  if norm.is_empty() {
    return @fonts.Unknown
  }
  let in_list = (list : Array[String]) => {
    list.iter().any(item => @fonts.normalize_family_name(item) == norm)
  }
  if in_list(policy.default_math) || norm.contains("math") {
    @fonts.Math
  } else if in_list(policy.default_emoji) || norm.contains("emoji") {
    @fonts.Emoji
  } else if in_list(policy.default_mono) ||
    norm.contains("mono") ||
    norm.contains("courier") ||
    norm.contains("consolas") ||
    norm.contains("menlo") {
    @fonts.Monospace
  } else if in_list(policy.default_cjk) ||
    norm.contains("cjk") ||
    norm.contains("pingfang") ||
    norm.contains("yahei") ||
    norm.contains("simsun") ||
    norm.contains("simhei") ||
    norm.contains("mincho") ||
    norm.contains("noto sans sc") ||
    norm.contains("noto sans tc") ||
    norm.contains("noto sans jp") ||
    norm.contains("noto sans kr") {
    @fonts.Cjk
  } else if in_list(policy.default_serif) ||
    norm.contains("serif") ||
    norm.contains("times") ||
    norm.contains("georgia") ||
    norm.contains("palatino") ||
    norm.contains("garamond") ||
    norm.contains("cambria") {
    @fonts.Serif
  } else if in_list(policy.default_sans) ||
    norm.contains("sans") ||
    norm.contains("arial") ||
    norm.contains("calibri") ||
    norm.contains("helvetica") ||
    norm.contains("segoe") ||
    norm.contains("roboto") ||
    norm.contains("liberation") ||
    norm.contains("dejavu") {
    @fonts.SansSerif
  } else {
    @fonts.Unknown
  }
}

///|
fn parse_font_key(
  key : String,
  policy : @fonts.FontPolicy,
) -> (String, Int32, Bool, @fonts.GenericFamily) {
  let parts = key.split("|").map(v => v.to_owned()).collect()
  let raw_family = parts.get(0).unwrap_or("")
  let family = if raw_family == "*" { "" } else { raw_family }
  let bold = parts.contains("bold")
  let italic = parts.contains("italic")
  let weight = if bold { 700 } else { 400 }
  let generic = infer_generic_family(family, policy)
  (family, weight, italic, generic)
}

///|
fn TextProbe::queue_pending_request(
  self : TextProbe,
  source_key : String,
  file_id : String,
  sfnt_key : String?,
) -> Unit {
  let dedup_key = source_key + "\u0000" + file_id
  if self.pending_request_keys.contains(dedup_key) {
    return
  }
  self.pending_request_keys[dedup_key] = true
  let req_id = self.next_pending_req_id
  self.next_pending_req_id += 1
  self.pending_requests.push({
    request_id: req_id,
    operation_id: 0,
    source_key,
    file_id,
    sfnt_key,
    offset: None,
    length: None,
    stage: "face",
  })
}

///|
/// Merge pending Pull requests recorded on a forked render probe back into this probe.
pub fn TextProbe::merge_pending_requests(
  self : TextProbe,
  other : TextProbe,
) -> Unit {
  for req in other.pending_requests {
    self.queue_pending_request(req.source_key, req.file_id, req.sfnt_key)
  }
}

///|
/// Register a `fonts.manifest.json` catalog source and bump `catalog_epoch`.
pub fn TextProbe::register_manifest(
  self : TextProbe,
  source_key : String,
  kind : String,
  trust : String?,
  manifest_json : String,
) -> (String, Int32, Int32, Int32) raise @failure.Failure {
  self.check()
  let source_kind = parse_source_kind(kind)
  let trust_level = trust_level_for(source_kind, trust)
  let manifest_digest = @fonts.sha256_hex(@utf8.encode(manifest_json))
  let parsed = @fonts.parse_fonts_manifest(
    manifest_json,
    source_key,
    source_kind,
    manifest_digest,
    self.budget,
  )
  let prev_count = self.catalog
    .iter()
    .filter(e => e.source_face.source_key == parsed.source_key)
    .count()
  let retained_count = self.catalog.length() - prev_count
  guard retained_count + parsed.faces.length() <= self.budget.max_catalog_faces else {
    @failure.reject(
      "font-budget-exceeded", "Combined catalog exceeds max_catalog_faces",
    )
  }
  let file_map : Map[String, @fonts.ManifestFile] = Map([])
  for f in parsed.files {
    file_map[f.file_id] = f
  }
  let kept : Array[@fonts.CatalogEntry] = []
  for entry in self.catalog {
    if entry.source_face.source_key != parsed.source_key {
      kept.push(entry)
    }
  }
  self.catalog.clear()
  for entry in kept {
    self.catalog.push(entry)
  }
  let remove_keys : Array[(String, String)] = []
  for pair, _ in self.catalog_files {
    if pair.0 == parsed.source_key {
      remove_keys.push(pair)
    }
  }
  for k in remove_keys {
    self.catalog_files.remove(k)
  }
  for f in parsed.files {
    self.catalog_files[(parsed.source_key, f.file_id)] = f
  }
  let priority = self.source_priority_seq
  self.source_priority_seq += 1
  for face in parsed.faces {
    let file = file_map[face.file_id]
    let content_face : @fonts.ContentFace? = match file.sfnt_sha256 {
      Some(sfnt) => Some({ sfnt_key: sfnt, face_index: face.face_index, })
      None =>
        match file.format {
          Woff2 => None
          _ =>
            Some({ sfnt_key: file.file_sha256, face_index: face.face_index, })
        }
    }
    let (permissions, _) = @fonts.font_permissions_from_os2(
      face.os2_version,
      face.fs_type_raw,
      is_collection=file.format is Ttc || file.format is Otc,
    )
    let source_face : @fonts.SourceFace = {
      source_key: parsed.source_key,
      face_id: face.face_id,
    }
    ignore(
      self.registry.register_source_face(
        source_face, trust_level, permissions, content_face,
      ),
    )
    self.catalog.push({
      source_face,
      content_face,
      file_id: face.file_id,
      face_index: face.face_index,
      source_priority: priority,
      trust_level,
      is_embedded: source_kind is Embedded,
      is_host_override: false,
      families: face.families,
      localized_families: face.localized_families,
      metric_equivalents: face.metric_equivalents,
      weight: face.weight,
      stretch: face.stretch,
      italic: face.italic,
      oblique_angle: face.oblique_angle,
      generic: face.generic,
      color_kind: face.color_kind,
      scripts: face.scripts,
      coverage_blocks: face.coverage_blocks.map(cb => cb.bits),
      permissions,
      os2_version: face.os2_version,
      fs_type_raw: face.fs_type_raw,
    })
  }
  let epoch = self.registry.bump_catalog_epoch()
  self.invalidate_font_caches()
  (parsed.source_key, epoch, parsed.files.length(), parsed.faces.length())
}

///|
/// Update the active `FontPolicy` (and optional `FontBudget`) from JSON.
pub fn TextProbe::set_policy(
  self : TextProbe,
  policy_json : String,
) -> Unit raise @failure.Failure {
  self.check()
  let (next_policy, next_budget) = parse_policy_json(
    policy_json,
    self.policy,
    self.budget,
  )
  self.policy = next_policy
  if next_budget is Some(budget) {
    self.set_budget(budget)
  } else {
    ignore(self.registry.bump_catalog_epoch())
  }
  ignore(self.registry.bump_font_epoch())
  self.invalidate_font_caches()
}

///|
/// Update the active elastic `FontBudget` on the probe, registry, and pull coordinator.
pub fn TextProbe::set_budget(
  self : TextProbe,
  budget : @fonts.FontBudget,
) -> Unit raise @failure.Failure {
  self.check()
  guard budget.max_active_faces_per_doc >= 1 &&
    budget.max_resident_bytes >= 1 &&
    budget.max_single_file_bytes >= 1 &&
    budget.max_fetch_rounds_per_stage >= 1 &&
    budget.max_catalog_faces >= 1 else {
    @failure.reject("invalid-operation", "Font budget values must be positive")
  }
  self.budget = budget
  self.face_limit = budget.max_active_faces_per_doc
  self.registry.set_budget(budget)
  self.pull.set_max_fetch_rounds(budget.max_fetch_rounds_per_stage)
  ignore(self.registry.bump_catalog_epoch())
}

///|
pub fn TextProbe::catalog_epoch(self : TextProbe) -> Int32 {
  self.registry.catalog_epoch()
}

///|
pub fn TextProbe::font_epoch(self : TextProbe) -> Int32 {
  self.registry.font_epoch()
}

///|
pub fn TextProbe::session_generation(self : TextProbe) -> Int32 {
  self.session_generation
}

///|
/// Compute a durable cross-worker font snapshot ID independent of local handle numbers.
pub fn TextProbe::snapshot_id(
  self : TextProbe,
) -> String raise @failure.Failure {
  self.check()
  if !self.instance_handles.is_empty() {
    return self.registry.snapshot_id(self.instance_handles)
  }
  let parts : Array[String] = []
  for font in self.fonts {
    parts.push(
      font.identity +
      "\t" +
      font.sha256 +
      "\t" +
      font.face_index.to_string() +
      "\t" +
      font.coords_key,
    )
  }
  parts.sort()
  @fonts.sha256_hex(@utf8.encode(parts.join("\n")))
}

///|
pub fn TextProbe::font_snapshot_json(
  self : TextProbe,
) -> Json raise @failure.Failure {
  self.check()
  let loaded : Array[Json] = []
  for font in self.fonts {
    loaded.push({
      "identity": font.identity,
      "face": font.face_index,
      "variation": font.coords_key,
      "sha256": font.sha256,
    })
  }
  {
    "snapshotId": self.snapshot_id(),
    "catalogEpoch": self.catalog_epoch(),
    "fontEpoch": self.font_epoch(),
    "residentFaces": self.fonts.length(),
    "residentBytes": self.font_bytes,
    "catalogFaces": self.catalog.length(),
    "pendingRequests": self.pending_requests.length(),
    "loadedFaces": loaded,
  }
}

///|
fn TextProbe::fallback_loaded_identity(
  self : TextProbe,
  key : String,
  family : String,
  bold : Bool,
  italic : Bool,
) -> String? {
  // Exact identity lookup always checks all loaded faces (including source-scoped PDF fonts).
  for font in self.fonts {
    if font.identity == key {
      return Some(font.identity)
    }
  }
  if !self.catalog.is_empty() && self.policy.mode is Strict {
    return None
  }
  let norm_family = @fonts.normalize_family_name(family)
  let mut exact_family_id : String? = None
  let mut exact_family_score : Int32 = 99
  if !norm_family.is_empty() {
    for idx, font in self.fonts {
      if font.source_scoped {
        continue
      }
      let fam_name = self.font_family(idx) catch { _ => "" }
      if @fonts.normalize_family_name(font.identity) == norm_family ||
        (
          !fam_name.is_empty() &&
          @fonts.normalize_family_name(fam_name) == norm_family
        ) {
        let (fb, fi) = self.font_style(idx) catch { _ => (false, false) }
        let score = (if fb == bold { 0 } else { 2 }) +
          (if fi == italic { 0 } else { 1 })
        if score < exact_family_score {
          exact_family_score = score
          exact_family_id = Some(font.identity)
        }
      }
    }
    if exact_family_id is Some(id) {
      return Some(id)
    }
  }
  let wildcard_key = "*" +
    (if bold { "|bold" } else { "" }) +
    (if italic { "|italic" } else { "" })
  for candidate in [wildcard_key, "*"] {
    for font in self.fonts {
      if !font.source_scoped && font.identity == candidate {
        return Some(font.identity)
      }
    }
  }
  let mut best_id : String? = None
  let mut best_score : Int32 = 99
  for idx, font in self.fonts {
    if font.source_scoped {
      continue
    }
    let (fb, fi) = self.font_style(idx) catch { _ => (false, false) }
    let score = (if fb == bold { 0 } else { 2 }) +
      (if fi == italic { 0 } else { 1 })
    if score < best_score {
      best_score = score
      best_id = Some(font.identity)
    }
  }
  best_id
}

///|
/// Resolve a logical font key against the registered catalog, policy, and loaded faces.
/// Records a deduplicated `FontResourceRequest` when a matched catalog face is unloaded.
pub fn TextProbe::resolve_font_identity(
  self : TextProbe,
  key : String,
  language~ : String = "und",
  script~ : String = "",
) -> String? {
  if self.closed {
    return None
  }
  let (family, weight, italic, generic) = parse_font_key(key, self.policy)
  let bold = weight >= 600
  if !self.catalog.is_empty() {
    let request : @fonts.FontRequest = {
      family,
      lang: language,
      script,
      generic,
      weight,
      stretch: 100.0,
      italic,
      oblique_angle: 0.0,
      prefer_color: generic is Emoji,
      embedded_only: false,
    }
    let mut candidates = @fonts.match_font_candidates(
      self.catalog,
      request,
      self.policy,
    )
    if candidates.is_empty() &&
      self.policy.mode is @fonts.Interactive &&
      !self.fonts.iter().any(f => !f.source_scoped) {
      candidates = @fonts.match_font_candidates(
        self.catalog,
        { ..request, family: "", generic: @fonts.SansSerif, },
        self.policy,
      )
      if candidates.is_empty() {
        candidates = self.catalog
      }
    }
    for entry in candidates {
      if self.registry.source_failure(entry.source_face) is Some(_) {
        continue
      }
      if entry.content_face is Some(cf) &&
        self.registry.content_failure(cf) is Some(_) {
        continue
      }
      if self.source_face_identities.get(entry.source_face) is Some(id) &&
        self.fonts.iter().any(f => f.identity == id) {
        return Some(id)
      }
      let sfnt_key = entry.content_face.map(cf => cf.sfnt_key)
      self.queue_pending_request(
        entry.source_face.source_key,
        entry.file_id,
        sfnt_key,
      )
      return None
    }
  }
  self.fallback_loaded_identity(key, family, bold, italic)
}

///|
pub fn TextProbe::take_pending_requests(
  self : TextProbe,
) -> Array[@fonts.FontResourceRequest] {
  let out = self.pending_requests.copy()
  self.pending_requests.clear()
  self.pending_request_keys.clear()
  out
}

///|
pub fn TextProbe::clear_pending_requests(self : TextProbe) -> Unit {
  self.pending_requests.clear()
  self.pending_request_keys.clear()
}

///|
fn parse_failure_kind(reason : String) -> @fonts.FontFailureKind {
  if reason.contains("source-failed") {
    @fonts.SourceFailed
  } else if reason.contains("invalid-content") || reason.contains("digest") {
    @fonts.InvalidContent
  } else if reason.contains("budget") {
    @fonts.BudgetExceeded
  } else {
    @fonts.TransientNetwork
  }
}

///|
fn is_sfnt_bytes(bytes : Bytes) -> Bool {
  if bytes.length() < 4 {
    return false
  }
  let b0 = bytes[0].to_int()
  let b1 = bytes[1].to_int()
  let b2 = bytes[2].to_int()
  let b3 = bytes[3].to_int()
  (b0 == 0x00 && b1 == 0x01 && b2 == 0x00 && b3 == 0x00) ||
  (b0 == 0x4f && b1 == 0x54 && b2 == 0x54 && b3 == 0x4f) ||
  (b0 == 0x74 && b1 == 0x74 && b2 == 0x63 && b3 == 0x66) ||
  (b0 == 0x74 && b1 == 0x72 && b2 == 0x75 && b3 == 0x65)
}

///|
/// Supply a fetched font resource (or unavailability/cancellation) for a pending pull request.
pub fn TextProbe::supply_font_resource(
  self : TextProbe,
  operation_id : Int32,
  request_id : Int32,
  source_key : String,
  file_id : String,
  status : String,
  bytes~ : Bytes? = None,
  reason~ : String = "",
) -> Result[Unit, (String, String)] {
  if self.closed {
    return Err(("closed-session", "Text probe is closed"))
  }
  let first_source_face : @fonts.SourceFace? = self.catalog
    .iter()
    .find_first(e => {
      e.source_face.source_key == source_key && e.file_id == file_id
    })
    .map(e => e.source_face)
  let first_content_face : @fonts.ContentFace? = self.catalog
    .iter()
    .find_first(e => {
      e.source_face.source_key == source_key && e.file_id == file_id
    })
    .bind(e => e.content_face)
  let supply_status : @fonts.SupplyStatus = match status {
    "supplied" => @fonts.Supplied
    "unavailable" => @fonts.Unavailable(parse_failure_kind(reason), reason)
    "cancelled" => @fonts.Cancelled
    _ => return Err(("invalid-operation", "Unknown supply status: " + status))
  }
  match supply_status {
    Cancelled | Unavailable(_, _) =>
      self.pull.supply(
        self.session_generation,
        self.registry.catalog_epoch(),
        operation_id,
        request_id,
        supply_status,
        registry=Some(self.registry),
        source_face=first_source_face,
        content_face=first_content_face,
      )
    Supplied => {
      guard bytes is Some(payload) else {
        return Err(
          ("invalid-operation", "Supplied font resource requires bytes"),
        )
      }
      guard payload.length() <= self.budget.max_single_file_bytes else {
        return Err(
          (
            "font-budget-exceeded", "Supplied font exceeds max_single_file_bytes",
          ),
        )
      }
      guard self.catalog_files.get((source_key, file_id)) is Some(file) else {
        return Err(("font-unknown-file", "Unknown catalog file: " + file_id))
      }
      let digest = @fonts.sha256_hex(payload[:])
      let digest_ok = match file.format {
        Woff2 =>
          match file.sfnt_sha256 {
            Some(expected) => digest == expected && is_sfnt_bytes(payload)
            None => is_sfnt_bytes(payload)
          }
        _ => digest == file.file_sha256
      }
      guard digest_ok else {
        let cf = first_content_face.unwrap_or({
          sfnt_key: file.file_sha256,
          face_index: 0,
        })
        self.registry.mark_content_failed(cf, "digest-mismatch")
        return Err(
          (
            "font-digest-mismatch",
            "Supplied font digest does not match manifest: " + file_id,
          ),
        )
      }
      let res = self.pull.supply(
        self.session_generation,
        self.registry.catalog_epoch(),
        operation_id,
        request_id,
        @fonts.Supplied,
        bytes=Some(payload),
        registry=Some(self.registry),
        source_face=first_source_face,
        content_face=first_content_face,
      )
      guard res is Ok(_) else { return res }
      let mut loaded_any = false
      for i in 0..<self.catalog.length() {
        let entry = self.catalog[i]
        if entry.source_face.source_key != source_key ||
          entry.file_id != file_id {
          continue
        }
        let content_face : @fonts.ContentFace = {
          sfnt_key: digest,
          face_index: entry.face_index,
        }
        let fh = self.registry.register_source_face(
          entry.source_face,
          entry.trust_level,
          entry.permissions,
          Some(content_face),
        )
        self.registry.install_buffer(fh, content_face, payload) catch {
          @failure.Failure(code~, message~, ..) => return Err((code, message))
        }
        let identity = catalog_face_identity(
          source_key,
          entry.source_face.face_id,
        )
        if !self.fonts.iter().any(f => f.identity == identity) {
          ignore(
            self.add_font_face(
              payload,
              identity,
              face_index=entry.face_index,
              design_coords=[],
              unicode=true,
              source_scoped=false,
            ) catch {
              @failure.Failure(code~, message~, ..) => {
                self.registry.mark_content_failed(content_face, message)
                return Err((code, message))
              }
            },
          )
        }
        let ih = self.registry.register_instance(fh, {
          content_face,
          design_coords: [],
          normalized_coords: [],
        }) catch {
          @failure.Failure(code~, message~, ..) => return Err((code, message))
        }
        self.source_face_identities[entry.source_face] = identity
        self.instance_handles.push(ih)
        self.catalog[i] = { ..entry, content_face: Some(content_face), }
        loaded_any = true
      }
      if loaded_any {
        ignore(self.registry.bump_font_epoch())
        self.invalidate_font_caches()
      }
      Ok(())
    }
  }
}

///|
/// Cancel an active pull operation and release any pending pins held in the registry.
pub fn TextProbe::cancel_font_operation(
  self : TextProbe,
  operation_id : Int32,
) -> Unit {
  self.pull.cancel(operation_id, registry=Some(self.registry))
  self.clear_pending_requests()
}
