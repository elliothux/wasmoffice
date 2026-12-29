///|
fn push_u16_be(buf : Array[Byte], v : Int32) -> Unit {
  buf.push(((v >> 8) & 0xFF).to_byte())
  buf.push((v & 0xFF).to_byte())
}

///|
fn push_u32_be(buf : Array[Byte], v : Int32) -> Unit {
  buf.push(((v >> 24) & 0xFF).to_byte())
  buf.push(((v >> 16) & 0xFF).to_byte())
  buf.push(((v >> 8) & 0xFF).to_byte())
  buf.push((v & 0xFF).to_byte())
}

///|
fn push_tag(buf : Array[Byte], tag : String) -> Unit {
  for i in 0..<4 {
    buf.push(tag.code_unit_at(i).to_byte())
  }
}

///|
fn push_zeros(buf : Array[Byte], count : Int32) -> Unit {
  for _ in 0..<count {
    buf.push(b'\x00')
  }
}

///|
fn build_single_sfnt(scaler : Int32, tables : Array[(String, Bytes)]) -> Bytes {
  let buf : Array[Byte] = []
  push_u32_be(buf, scaler)
  push_u16_be(buf, tables.length())
  push_u16_be(buf, 0)
  push_u16_be(buf, 0)
  push_u16_be(buf, 0)
  let mut data_off = 12 + tables.length() * 16
  for pair in tables {
    let (tag, data) = pair
    push_tag(buf, tag)
    push_u32_be(buf, 0)
    push_u32_be(buf, data_off)
    push_u32_be(buf, data.length())
    data_off += data.length()
  }
  for pair in tables {
    let (_, data) = pair
    for b in data {
      buf.push(b)
    }
  }
  Bytes::from_array(buf[:])
}

///|
fn make_head(upem : Int32) -> Bytes {
  let buf : Array[Byte] = []
  push_zeros(buf, 18)
  push_u16_be(buf, upem)
  push_zeros(buf, 34)
  Bytes::from_array(buf[:])
}

///|
fn make_os2(
  version : Int32,
  weight : Int32,
  width : Int32,
  fs_type : Int32,
  fs_selection : Int32,
) -> Bytes {
  let buf : Array[Byte] = []
  push_u16_be(buf, version)
  push_u16_be(buf, 0) // xAvgCharWidth
  push_u16_be(buf, weight)
  push_u16_be(buf, width)
  push_u16_be(buf, fs_type)
  push_zeros(buf, 52)
  push_u16_be(buf, fs_selection)
  Bytes::from_array(buf[:])
}

///|
fn make_name(family : String, subfamily : String) -> Bytes {
  let fam_bytes : Array[Byte] = []
  for i in 0..<family.length() {
    push_u16_be(fam_bytes, family.code_unit_at(i).to_int())
  }
  let sub_bytes : Array[Byte] = []
  for i in 0..<subfamily.length() {
    push_u16_be(sub_bytes, subfamily.code_unit_at(i).to_int())
  }
  let buf : Array[Byte] = []
  push_u16_be(buf, 0) // format
  push_u16_be(buf, 2) // count
  push_u16_be(buf, 6 + 24) // stringOffset
  // nameID 1 (family), platform 3 encoding 1 lang 0x0409
  push_u16_be(buf, 3)
  push_u16_be(buf, 1)
  push_u16_be(buf, 0x0409)
  push_u16_be(buf, 1)
  push_u16_be(buf, fam_bytes.length())
  push_u16_be(buf, 0)
  // nameID 2 (subfamily)
  push_u16_be(buf, 3)
  push_u16_be(buf, 1)
  push_u16_be(buf, 0x0409)
  push_u16_be(buf, 2)
  push_u16_be(buf, sub_bytes.length())
  push_u16_be(buf, fam_bytes.length())
  for b in fam_bytes {
    buf.push(b)
  }
  for b in sub_bytes {
    buf.push(b)
  }
  Bytes::from_array(buf[:])
}

///|
fn make_fvar_wght(min_v : Int32, def_v : Int32, max_v : Int32) -> Bytes {
  let buf : Array[Byte] = []
  push_u16_be(buf, 1) // major
  push_u16_be(buf, 0) // minor
  push_u16_be(buf, 16) // axesArrayOffset
  push_u16_be(buf, 2) // reserved
  push_u16_be(buf, 1) // axisCount
  push_u16_be(buf, 20) // axisSize
  push_u16_be(buf, 0) // instanceCount
  push_u16_be(buf, 4) // instanceSize
  push_tag(buf, "wght")
  push_u32_be(buf, min_v << 16)
  push_u32_be(buf, def_v << 16)
  push_u32_be(buf, max_v << 16)
  push_u16_be(buf, 0) // flags
  push_u16_be(buf, 256) // axisNameID
  Bytes::from_array(buf[:])
}

///|
fn build_two_face_ttc(
  face0_tables : Array[(String, Bytes)],
  face1_scaler : Int32,
  face1_tables : Array[(String, Bytes)],
) -> Bytes {
  let dir0 = 20 // 12-byte TTC header + 2 * 4-byte offsets
  let dir1 = dir0 + 12 + face0_tables.length() * 16
  let mut cursor = dir1 + 12 + face1_tables.length() * 16
  let buf : Array[Byte] = []
  push_tag(buf, "ttcf")
  push_u16_be(buf, 1)
  push_u16_be(buf, 0)
  push_u32_be(buf, 2)
  push_u32_be(buf, dir0)
  push_u32_be(buf, dir1)
  let payloads : Array[Bytes] = []
  // Face 0 directory (TrueType)
  push_u32_be(buf, 0x0001_0000)
  push_u16_be(buf, face0_tables.length())
  push_u16_be(buf, 0)
  push_u16_be(buf, 0)
  push_u16_be(buf, 0)
  for pair in face0_tables {
    let (tag, data) = pair
    push_tag(buf, tag)
    push_u32_be(buf, 0)
    push_u32_be(buf, cursor)
    push_u32_be(buf, data.length())
    cursor += data.length()
    payloads.push(data)
  }
  // Face 1 directory
  push_u32_be(buf, face1_scaler)
  push_u16_be(buf, face1_tables.length())
  push_u16_be(buf, 0)
  push_u16_be(buf, 0)
  push_u16_be(buf, 0)
  for pair in face1_tables {
    let (tag, data) = pair
    push_tag(buf, tag)
    push_u32_be(buf, 0)
    push_u32_be(buf, cursor)
    push_u32_be(buf, data.length())
    cursor += data.length()
    payloads.push(data)
  }
  for data in payloads {
    for b in data {
      buf.push(b)
    }
  }
  Bytes::from_array(buf[:])
}

///|
fn valid_sha(ch : String) -> String {
  ch.repeat(64)
}

///|
fn make_catalog_entry(
  source_key : String,
  face_id : String,
  sfnt_key : String,
  families : Array[String],
  weight : Int32,
  stretch : Double,
  italic : Bool,
  generic : @fonts.GenericFamily,
  source_priority : Int32,
  is_embedded~ : Bool = false,
  scripts~ : Array[String] = [],
  metric_equivalents~ : Array[String] = [],
  color_kind~ : @fonts.ColorKind = None,
) -> @fonts.CatalogEntry {
  {
    source_face: { source_key, face_id, },
    content_face: Some({ sfnt_key, face_index: 0, }),
    file_id: face_id,
    face_index: 0,
    source_priority,
    trust_level: Verified,
    is_embedded,
    is_host_override: false,
    families,
    localized_families: Map([]),
    metric_equivalents,
    weight,
    stretch,
    italic,
    oblique_angle: 0.0,
    generic,
    color_kind,
    scripts,
    coverage_blocks: None,
    permissions: @fonts.FontPermissions::all_allowed(),
    os2_version: Some(4),
    fs_type_raw: Some(0),
  }
}

///|
test "OS/2 fsType permission matrix and intersection" {
  let (missing_p, missing_d) = @fonts.font_permissions_from_os2(None, None)
  assert_true(missing_p.display_source)
  assert_false(missing_p.edit_new_text)
  assert_false(missing_p.embed_subset)
  assert_false(missing_p.embed_full_single_face)
  assert_false(missing_p.embed_native_bitmap)
  assert_false(missing_p.redaction_rebuild)
  assert_true(missing_d.contains("os2-missing"))

  let (v1_ign, v1_d) = @fonts.font_permissions_from_os2(Some(1), Some(0x0300))
  assert_true(v1_ign.embed_subset)
  assert_true(v1_ign.redaction_rebuild)
  assert_true(v1_d.contains("os2-v0-v1-ignored-upper-bits"))

  let (multi, multi_d) = @fonts.font_permissions_from_os2(Some(2), Some(0x000C))
  assert_false(multi.edit_new_text)
  assert_true(multi.read_only_annotation)
  assert_true(multi_d.contains("os2-multiple-usage-bits"))

  let (zero, _) = @fonts.font_permissions_from_os2(Some(4), Some(0x0000))
  assert_eq(zero, @fonts.FontPermissions::all_allowed())

  let (restricted, _) = @fonts.font_permissions_from_os2(Some(4), Some(0x0002))
  assert_eq(restricted, @fonts.FontPermissions::none())

  let (preview, _) = @fonts.font_permissions_from_os2(Some(4), Some(0x0004))
  assert_true(preview.display_source)
  assert_false(preview.edit_new_text)
  assert_true(preview.embed_subset)
  assert_true(preview.embed_full_single_face)
  assert_true(preview.embed_native_bitmap)
  assert_false(preview.redaction_rebuild)
  assert_true(preview.read_only_annotation)

  let (editable, _) = @fonts.font_permissions_from_os2(Some(4), Some(0x0008))
  assert_eq(editable, @fonts.FontPermissions::all_allowed())

  let (nosub_single, _) = @fonts.font_permissions_from_os2(
    Some(4),
    Some(0x0100),
    is_collection=false,
  )
  assert_false(nosub_single.embed_subset)
  assert_true(nosub_single.embed_full_single_face)
  assert_false(nosub_single.redaction_rebuild)

  let (nosub_ttc, nosub_ttc_d) = @fonts.font_permissions_from_os2(
    Some(4),
    Some(0x0100),
    is_collection=true,
  )
  assert_false(nosub_ttc.embed_full_single_face)
  assert_true(nosub_ttc_d.contains("os2-no-subsetting-collection-blocked"))

  let (p0104, _) = @fonts.font_permissions_from_os2(Some(4), Some(0x0104))
  assert_false(p0104.edit_new_text)
  assert_false(p0104.embed_subset)
  assert_true(p0104.embed_full_single_face)
  assert_true(p0104.read_only_annotation)

  let (p0208, _) = @fonts.font_permissions_from_os2(Some(4), Some(0x0208))
  assert_true(p0208.edit_new_text)
  assert_false(p0208.embed_subset)
  assert_false(p0208.embed_full_single_face)
  assert_true(p0208.embed_native_bitmap)
  assert_false(p0208.redaction_rebuild)

  let (p0300, _) = @fonts.font_permissions_from_os2(Some(4), Some(0x0300))
  assert_false(p0300.embed_subset)
  assert_false(p0300.embed_full_single_face)
  assert_true(p0300.embed_native_bitmap)
  assert_false(p0300.redaction_rebuild)

  let eff = @fonts.effective_permissions(
    preview,
    @fonts.FontPermissions::all_allowed(),
    { ..@fonts.FontPermissions::all_allowed(), embed_subset: false, },
    @fonts.FontPermissions::all_allowed(),
  )
  assert_false(eff.embed_subset)
  assert_true(eff.read_only_annotation)
  assert_true(eff.embed_full_single_face)
}

///|
test "fonts manifest parser validates security rules and coverage bitset" {
  let budget = @fonts.FontBudget::browser_default()
  let digest = valid_sha("a")
  let sha1 = valid_sha("1")
  let sha2 = valid_sha("2")
  // bit 0 and bit 9 set => byte 0 = 0x01, byte 1 = 0x02 => base64 "AQI="
  let valid_json =
    #|{
    #|  "schemaVersion": 1,
    #|  "packId": "core",
    #|  "version": "1.0.0",
    #|  "unicodeVersion": "16.0.0",
    #|  "files": [
    #|    {
    #|      "fileId": "f1",
    #|      "file": "fonts/Test.ttf",
    #|      "bytes": 1234,
    #|      "format": "ttf",
    #|      "fileSha256": "1111111111111111111111111111111111111111111111111111111111111111",
    #|      "sfntSha256": "2222222222222222222222222222222222222222222222222222222222222222"
    #|    }
    #|  ],
    #|  "faces": [
    #|    {
    #|      "faceId": "face1",
    #|      "fileId": "f1",
    #|      "faceIndex": 0,
    #|      "families": ["Test Sans"],
    #|      "weight": 400,
    #|      "stretch": 100,
    #|      "axes": { "wght": [100, 400, 900] },
    #|      "generic": "sans-serif",
    #|      "colorKind": "none",
    #|      "scripts": ["Latn"],
    #|      "coverageBlocks": {
    #|        "encoding": "unicode-blocks-bitset-v1",
    #|        "bytes": 2,
    #|        "data": "AQI="
    #|      },
    #|      "os2Version": 4,
    #|      "fsTypeRaw": 0
    #|    }
    #|  ]
    #|}
  let parsed = @fonts.parse_fonts_manifest(
    valid_json,
    "cfg-1",
    OfficialPack,
    digest,
    budget,
  )
  assert_eq(
    parsed.source_key,
    @fonts.compute_source_key("cfg-1", "core", digest),
  )
  assert_eq(parsed.files[0].file_sha256, sha1)
  assert_eq(parsed.files[0].sfnt_sha256, Some(sha2))
  guard parsed.faces[0].coverage_blocks is Some(cov) else {
    fail("expected coverage blocks")
  }
  assert_true(@fonts.coverage_has_block(cov.bits, 0))
  assert_false(@fonts.coverage_has_block(cov.bits, 1))
  assert_true(@fonts.coverage_has_block(cov.bits, 9))
  assert_false(@fonts.coverage_has_block(cov.bits, 16))

  let bad_cases : Array[String] = [
    valid_json.replace(old="fonts/Test.ttf", new="../evil.ttf"),
    valid_json.replace(old="fonts/Test.ttf", new="%2e%2e/evil.ttf"),
    valid_json.replace(old="fonts/Test.ttf", new="https://evil.example/a.ttf"),
    valid_json.replace(old="fonts/Test.ttf", new="/etc/passwd"),
    valid_json.replace(old="fonts/Test.ttf", new="fonts/Test.ttf?x=1"),
    valid_json.replace(old="\"schemaVersion\": 1", new="\"schemaVersion\": 2"),
    valid_json.replace(
      old="\"packId\": \"core\"",
      new="\"trust\": \"verified\", \"packId\": \"core\"",
    ),
    valid_json.replace(old=sha1, new="NOT-HEX"),
    valid_json.replace(
      old="\"fileId\": \"f1\",\n      \"faceIndex\": 0",
      new="\"fileId\": \"missing\",\n      \"faceIndex\": 0",
    ),
    valid_json.replace(old="[100, 400, 900]", new="[900, 400, 100]"),
    valid_json.replace(old="\"bytes\": 2", new="\"bytes\": 3"),
  ]
  for bad in bad_cases {
    let rejected = try {
      ignore(
        @fonts.parse_fonts_manifest(bad, "cfg-1", HttpPack, digest, budget),
      )
      false
    } catch {
      _ => true
    }
    assert_true(rejected)
  }
  let tiny_budget = { ..budget, max_catalog_faces: 0, }
  let over_limit = try {
    ignore(
      @fonts.parse_fonts_manifest(
        valid_json,
        "cfg-1",
        HttpPack,
        digest,
        tiny_budget,
      ),
    )
    false
  } catch {
    _ => true
  }
  assert_true(over_limit)
}

///|
test "sfnt-meta parses TTF, OTF, and TTC with file-relative offsets" {
  let ttf = build_single_sfnt(0x0001_0000, [
    ("OS/2", make_os2(4, 700, 5, 0x0004, 0x0020)),
    ("fvar", make_fvar_wght(100, 400, 900)),
    ("head", make_head(1000)),
    ("name", make_name("Synth Sans", "Bold")),
  ])
  let ttf_meta = @fonts.inspect_sfnt_bytes(ttf[:])
  assert_eq(ttf_meta.kind, TrueType)
  assert_eq(ttf_meta.upem, Some(1000))
  assert_eq(ttf_meta.os2_version, Some(4))
  assert_eq(ttf_meta.fs_type_raw, Some(0x0004))
  assert_eq(ttf_meta.weight_class, Some(700))
  assert_true(ttf_meta.is_variable)
  assert_eq(ttf_meta.axes.length(), 1)
  assert_eq(ttf_meta.axes[0].tag, "wght")
  assert_eq(ttf_meta.family_names, ["Synth Sans"])
  assert_eq(ttf_meta.subfamily_names, ["Bold"])
  assert_false(ttf_meta.is_cff)

  let otf = build_single_sfnt(0x4F54_544F, [
    ("head", make_head(2048)),
    ("name", make_name("Synth CFF", "Regular")),
  ])
  let otf_meta = @fonts.inspect_sfnt_bytes(otf[:])
  assert_eq(otf_meta.kind, Cff)
  assert_true(otf_meta.is_cff)
  assert_eq(otf_meta.upem, Some(2048))

  let ttc = build_two_face_ttc(
    [("head", make_head(1000)), ("name", make_name("Face Zero", "Regular"))],
    0x4F54_544F,
    [("head", make_head(2048)), ("name", make_name("Face One", "Italic"))],
  )
  let f0 = @fonts.inspect_ttc_face(ttc[:], 0)
  let f1 = @fonts.inspect_ttc_face(ttc[:], 1)
  assert_eq(f0.kind, Collection)
  assert_eq(f0.face_count, 2)
  assert_eq(f0.upem, Some(1000))
  assert_eq(f0.family_names, ["Face Zero"])
  assert_eq(f1.upem, Some(2048))
  assert_true(f1.is_cff)
  assert_eq(f1.family_names, ["Face One"])
  assert_true(f1.dir_offset > f0.dir_offset)

  let bad_truncated = try {
    ignore(@fonts.inspect_sfnt_bytes(Bytes::from_array([b'\x00', b'\x01'][:])))
    false
  } catch {
    _ => true
  }
  assert_true(bad_truncated)
}

///|
test "matcher enforces tier priority over source order and CSS Fonts 4 rules" {
  let catalog : Array[@fonts.CatalogEntry] = [
    make_catalog_entry(
      "src-a",
      "fallback-sans",
      "k-fallback",
      ["Fallback"],
      400,
      100.0,
      false,
      SansSerif,
      0,
    ),
    make_catalog_entry(
      "src-b",
      "acme-400",
      "k-acme-400",
      ["Acme Sans"],
      400,
      100.0,
      false,
      SansSerif,
      10,
    ),
    make_catalog_entry(
      "src-b",
      "acme-500",
      "k-acme-500",
      ["Acme Sans"],
      500,
      100.0,
      false,
      SansSerif,
      10,
    ),
    make_catalog_entry(
      "src-b",
      "acme-700",
      "k-acme-700",
      ["Acme Sans"],
      700,
      100.0,
      false,
      SansSerif,
      10,
    ),
    make_catalog_entry(
      "src-b",
      "acme-italic",
      "k-acme-it",
      ["Acme Sans"],
      400,
      100.0,
      true,
      SansSerif,
      10,
    ),
  ]
  let req : @fonts.FontRequest = {
    family: "　ＡＣＭＥ　 Sans  ",
    lang: "en-US",
    script: "Latn",
    generic: SansSerif,
    weight: 400,
    stretch: 100.0,
    italic: false,
    oblique_angle: 0.0,
    prefer_color: false,
    embedded_only: false,
  }
  let matched = @fonts.match_font_candidates(
    catalog,
    req,
    @fonts.FontPolicy::default(),
  )
  // Later source's exact family (tier 1) must beat earlier source's generic (tier 3).
  assert_eq(matched[0].source_face.face_id, "acme-400")
  assert_eq(matched[1].source_face.face_id, "acme-500")
  assert_eq(matched[2].source_face.face_id, "acme-700")
  assert_eq(matched[3].source_face.face_id, "acme-italic")
  assert_eq(matched[4].source_face.face_id, "fallback-sans")
  // Weight 500 falls back to 400 before 700.
  let m500 = @fonts.match_font_candidates(
    catalog,
    { ..req, weight: 500, },
    @fonts.FontPolicy::default(),
  )
  assert_eq(m500[0].source_face.face_id, "acme-500")
  assert_eq(m500[1].source_face.face_id, "acme-400")
}

///|
test "registry enforces dual-table isolation, LRU eviction, pinning, and durable snapshot" {
  let reg = @fonts.FontRegistry::new(@fonts.FontBudget::browser_default())
  let shared_bytes = Bytes::make(64, b'\x42')
  let cf : @fonts.ContentFace = { sfnt_key: valid_sha("c"), face_index: 0, }
  let sf_restricted : @fonts.SourceFace = { source_key: "src-1", face_id: "f", }
  let sf_allowed : @fonts.SourceFace = { source_key: "src-2", face_id: "f", }
  let h1 = reg.register_source_face(
    sf_restricted,
    Unverified,
    @fonts.FontPermissions::none(),
    Some(cf),
  )
  let h2 = reg.register_source_face(
    sf_allowed,
    Verified,
    @fonts.FontPermissions::all_allowed(),
    Some(cf),
  )
  assert_true(h1.id() != h2.id())
  reg.install_buffer(h1, cf, shared_bytes)
  reg.install_buffer(h2, cf, shared_bytes)
  assert_eq(reg.buffer_ref_count(cf.sfnt_key), 2)
  assert_eq(reg.resident_bytes(), 64L)
  // Failing one SourceFace does not affect the other SourceFace sharing the same sfnt_key.
  reg.mark_source_failed(sf_restricted, "auth-denied")
  assert_eq(reg.source_failure(sf_restricted), Some("auth-denied"))
  assert_eq(reg.source_failure(sf_allowed), None)
  let inst1 = reg.register_instance(h2, {
    content_face: cf,
    design_coords: [{ tag: "wght", value: 700.0, }],
    normalized_coords: [16384],
  })
  // Snapshot ID must match across independent registries with different local handle IDs.
  let reg_other = @fonts.FontRegistry::new(@fonts.FontBudget::node_default())
  ignore(
    reg_other.register_source_face(
      { source_key: "unrelated", face_id: "x", },
      Verified,
      @fonts.FontPermissions::all_allowed(),
      None,
    ),
  )
  let h_other = reg_other.register_source_face(
    sf_allowed,
    Verified,
    @fonts.FontPermissions::all_allowed(),
    Some(cf),
  )
  let inst_other = reg_other.register_instance(h_other, {
    content_face: cf,
    design_coords: [{ tag: "wght", value: 700.0, }],
    normalized_coords: [16384],
  })
  assert_eq(reg.snapshot_id([inst1]), reg_other.snapshot_id([inst_other]))

  // 47 / 48 / 49 small-face LRU eviction test.
  let lru_reg = @fonts.FontRegistry::new(@fonts.FontBudget::browser_default())
  let handles : Array[@fonts.FaceHandle] = []
  let small = Bytes::make(4, b'\x01')
  for i in 0..<49 {
    let sf : @fonts.SourceFace = { source_key: "pack", face_id: "face-\{i}", }
    let face_cf : @fonts.ContentFace = { sfnt_key: "k-\{i}", face_index: 0, }
    let h = lru_reg.register_source_face(
      sf,
      Verified,
      @fonts.FontPermissions::all_allowed(),
      Some(face_cf),
    )
    handles.push(h)
    if i == 0 {
      lru_reg.install_buffer(h, face_cf, small)
      lru_reg.pin(h, Layout, "page-1")
    } else if i < 48 {
      lru_reg.install_buffer(h, face_cf, small)
    }
  }
  assert_eq(lru_reg.resident_face_count(), 48)
  let epoch_before = lru_reg.font_epoch()
  // Installing the 49th face evicts face-1 (oldest unpinned), never pinned face-0.
  lru_reg.install_buffer(
    handles[48],
    { sfnt_key: "k-48", face_index: 0, },
    small,
  )
  assert_eq(lru_reg.resident_face_count(), 48)
  assert_true(lru_reg.is_resident(handles[0]))
  assert_false(lru_reg.is_resident(handles[1]))
  assert_true(lru_reg.is_resident(handles[48]))
  // Pure reload of evicted face-1 must not increment font_epoch.
  lru_reg.install_buffer(handles[1], { sfnt_key: "k-1", face_index: 0, }, small)
  assert_eq(lru_reg.font_epoch(), epoch_before)
  assert_true(lru_reg.is_resident(handles[1]))

  // Byte budget exhaustion rejects cleanly when pinned buffers fill budget.
  let tight = @fonts.FontRegistry::new({
    ..@fonts.FontBudget::browser_default(),
    max_resident_bytes: 10,
  })
  let th1 = tight.register_source_face(
    { source_key: "s", face_id: "1", },
    Verified,
    @fonts.FontPermissions::all_allowed(),
    Some({ sfnt_key: "b1", face_index: 0, }),
  )
  let th2 = tight.register_source_face(
    { source_key: "s", face_id: "2", },
    Verified,
    @fonts.FontPermissions::all_allowed(),
    Some({ sfnt_key: "b2", face_index: 0, }),
  )
  tight.install_buffer(
    th1,
    { sfnt_key: "b1", face_index: 0, },
    Bytes::make(6, b'\x11'),
  )
  tight.pin(th1, Draw, "frame-1")
  let rejected = try {
    tight.install_buffer(
      th2,
      { sfnt_key: "b2", face_index: 0, },
      Bytes::make(6, b'\x22'),
    )
    false
  } catch {
    _ => true
  }
  assert_true(rejected)
  assert_true(tight.is_resident(th1))
  assert_false(tight.is_resident(th2))
}

///|
test "pull coordinator enforces single-consume, stale rejection, cycle guard, and pin release" {
  let reg = @fonts.FontRegistry::new(@fonts.FontBudget::browser_default())
  let sf : @fonts.SourceFace = { source_key: "src", face_id: "f1", }
  let cf : @fonts.ContentFace = { sfnt_key: "k1", face_index: 0, }
  let fh = reg.register_source_face(
    sf,
    Verified,
    @fonts.FontPermissions::all_allowed(),
    Some(cf),
  )
  let coord = @fonts.PullCoordinator::new(max_fetch_rounds_per_stage=2)
  let spec : @fonts.ResourceSpec = {
    source_key: "src",
    file_id: "f1",
    sfnt_key: Some("k1"),
    offset: None,
    length: None,
    stage: "face",
  }
  let (op_id, state) = coord.begin(7, 3, PostCommitView, [spec])
  guard state
    is Pending(operation_id=got_op, commit_phase=PostCommitView, requests=reqs) else {
    fail("expected Pending")
  }
  assert_eq(got_op, op_id)
  assert_eq(reqs.length(), 1)
  let req_id = reqs[0].request_id
  guard coord.pin_owner(op_id) is Some(owner) else {
    fail("expected pin owner")
  }
  reg.pin(fh, Pending, owner)
  assert_true(reg.is_pinned(fh))
  // Wrong session generation or catalog epoch must fail.
  assert_true(coord.supply(6, 3, op_id, req_id, Supplied) is Err(_))
  assert_true(coord.supply(7, 2, op_id, req_id, Supplied) is Err(_))
  // Valid single consume succeeds, duplicate fails.
  assert_true(coord.supply(7, 3, op_id, req_id, Supplied) is Ok(_))
  assert_true(coord.supply(7, 3, op_id, req_id, Supplied) is Err(_))
  // Repeating unchanged resource triggers cycle error and releases Pending pins.
  let cycle = coord.advance(op_id, [spec], registry=Some(reg))
  guard cycle is Error(code="pull-cycle-detected", ..) else {
    fail("expected cycle error")
  }
  assert_false(reg.is_pinned(fh))
  assert_false(coord.is_active(op_id))

  // Cancel invalidates outstanding requests and releases pins.
  let (op2, s2) = coord.begin(7, 3, PreCommit, [
    { ..spec, file_id: "f2", stage: "face", },
  ])
  guard s2 is Pending(requests=reqs2, ..) else { fail("expected Pending") }
  let owner2 = coord.pin_owner(op2).unwrap()
  reg.pin(fh, Pending, owner2)
  coord.cancel(op2, registry=Some(reg))
  assert_false(reg.is_pinned(fh))
  assert_true(coord.supply(7, 3, op2, reqs2[0].request_id, Supplied) is Err(_))

  // InvalidContent isolates ContentFace, not unrelated SourceFace.
  let (op3, s3) = coord.begin(7, 3, PreCommit, [
    { ..spec, file_id: "f3", stage: "face", },
  ])
  guard s3 is Pending(requests=reqs3, ..) else { fail("expected Pending") }
  assert_true(
    coord.supply(
      7,
      3,
      op3,
      reqs3[0].request_id,
      Unavailable(InvalidContent, "corrupt"),
      registry=Some(reg),
      content_face=Some(cf),
    )
    is Ok(_),
  )
  assert_eq(reg.content_failure(cf), Some("corrupt"))
  assert_eq(reg.source_failure(sf), None)
  coord.complete(op3, registry=Some(reg))
}
