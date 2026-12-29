///|
fn session_test_manifest(
  sha256 : String,
  byte_len : Int32,
  family : String,
) -> String {
  let doc : Json = {
    "schemaVersion": 1,
    "packId": "slice-4a-test",
    "version": "1.0.0",
    "files": [
      {
        "fileId": "face-a",
        "file": "face-a.ttf",
        "bytes": byte_len,
        "format": "ttf",
        "fileSha256": sha256,
      },
    ],
    "faces": [
      {
        "faceId": "face-a",
        "fileId": "face-a",
        "faceIndex": 0,
        "families": [family],
        "weight": 400,
        "italic": false,
      },
    ],
  }
  doc.stringify()
}

///|
test "resolve_shape_language maps BCP-47 tags to OpenType language system tags" {
  assert_eq(@layout.resolve_shape_language(""), "und")
  assert_eq(@layout.resolve_shape_language("und"), "und")
  assert_eq(@layout.resolve_shape_language("tr"), "TRK")
  assert_eq(@layout.resolve_shape_language("tr-TR"), "TRK")
  assert_eq(@layout.resolve_shape_language("ja"), "JAN")
  assert_eq(@layout.resolve_shape_language("zh-Hans"), "ZHS")
  assert_eq(@layout.resolve_shape_language("zh-CN"), "ZHS")
  assert_eq(@layout.resolve_shape_language("zh-SG"), "ZHS")
  assert_eq(@layout.resolve_shape_language("zh-Hant"), "ZHT")
  assert_eq(@layout.resolve_shape_language("zh-TW"), "ZHT")
  assert_eq(@layout.resolve_shape_language("zh-HK"), "ZHT")
  assert_eq(@layout.resolve_shape_language("ko"), "KOR")
  assert_eq(@layout.resolve_shape_language("vi"), "VIT")
  assert_eq(@layout.resolve_shape_language("ar"), "ARA")
  assert_eq(@layout.resolve_shape_language("he"), "IWR")
  assert_eq(@layout.resolve_shape_language("sr"), "SRB")
  assert_eq(@layout.resolve_shape_language("bg"), "BGR")
  assert_eq(@layout.resolve_shape_language("ru"), "RUS")
  assert_eq(@layout.resolve_shape_language("de"), "DEU")
  assert_eq(@layout.resolve_shape_language("fr"), "FRA")
  assert_eq(@layout.resolve_shape_language("en"), "ENG")
  assert_eq(@layout.resolve_shape_language("en-US"), "ENG")
}

///|
test "TextProbe resolves catalog fonts, deduplicates pending requests, supplies, and forbids trust escalation" {
  let font = p55_build_sfnt(
    0x00010000U,
    p55_basic_ttf_tables(1000, 500, p55_glyph_rect(200, 300)),
  )
  let sha = @fonts.sha256_hex(font[:])
  let manifest = session_test_manifest(sha, font.length(), "Sample Sans")
  let probe = @layout.TextProbe::new()
  defer probe.close()

  // Untrusted http-pack cannot claim verified trust level.
  let mut trust_err = ""
  ignore(
    probe.register_manifest("cfg-http", "http-pack", Some("verified"), manifest),
  ) catch {
    @failure.Failure(code~, ..) => trust_err = code
  }
  assert_eq(trust_err, "manifest-forbidden-trust")

  let (source_key, epoch1, files, faces) = probe.register_manifest(
    "cfg-core",
    "official-pack",
    None,
    manifest,
  )
  assert_eq(epoch1, 1)
  assert_eq(files, 1)
  assert_eq(faces, 1)
  assert_eq(probe.catalog_epoch(), 1)
  assert_eq(probe.font_epoch(), 0)

  // First resolution returns None and queues a single deduplicated request.
  assert_true(probe.resolve_font_identity("Sample Sans") is None)
  assert_true(probe.resolve_font_identity("Sample Sans") is None)
  let pending = probe.take_pending_requests()
  assert_eq(pending.length(), 1)
  assert_eq(pending[0].source_key, source_key)
  assert_eq(pending[0].file_id, "face-a")

  // Drive pull begin -> supply -> complete -> loaded hit.
  let (op_id, state) = probe.pull.begin(
    probe.session_generation(),
    probe.catalog_epoch(),
    @fonts.PreCommit,
    [
      {
        source_key,
        file_id: "face-a",
        sfnt_key: Some(sha),
        offset: None,
        length: None,
        stage: "face",
      },
    ],
  )
  guard state is @fonts.Pending(requests=[req, ..], ..) else {
    fail("Expected Pending pull state")
  }
  let supplied = probe.supply_font_resource(
    op_id,
    req.request_id,
    source_key,
    "face-a",
    "supplied",
    bytes=Some(font),
  )
  assert_true(supplied is Ok(_))
  assert_true(probe.font_epoch() >= 1)
  let resolved = probe.resolve_font_identity("Sample Sans")
  assert_true(resolved is Some(_))
  assert_eq(probe.take_pending_requests().length(), 0)
  assert_eq(probe.snapshot_id().length(), 64)
  guard probe.font_snapshot_json()
    is { "catalogEpoch": 1, "residentFaces": 1, .. } else {
    fail("Unexpected font snapshot JSON")
  }

  // Fallback without catalog honors *, *|bold, *|italic, *|bold|italic identities.
  let fb = @layout.TextProbe::new()
  defer fb.close()
  ignore(fb.add_font(font, "*"))
  ignore(fb.add_font(font, "*|bold"))
  assert_eq(fb.resolve_font_identity("Unknown"), Some("*"))
  assert_eq(fb.resolve_font_identity("Unknown|bold"), Some("*|bold"))
  assert_eq(fb.resolve_font_identity("Unknown|italic"), Some("*"))

  // Strict mode rejects unknown families even without a catalog; Math prefers math face.
  let math_probe = @layout.TextProbe::new()
  defer math_probe.close()
  ignore(math_probe.add_font(font, "latin"))
  ignore(math_probe.add_font(font, "DejaVu Math TeX Gyre"))
  assert_eq(
    math_probe.resolve_font_identity("Cambria Math"),
    Some("DejaVu Math TeX Gyre"),
  )
  math_probe.set_policy("{\"mode\":\"strict\"}")
  assert_eq(math_probe.resolve_font_identity("Unknown Family"), None)
}
