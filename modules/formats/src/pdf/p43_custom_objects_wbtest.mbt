///|
fn p43_pdf_png(r : Byte, g : Byte, b : Byte) -> Bytes raise @failure.Failure {
  let rgba = Bytes::makei(16, i => {
    match i % 4 {
      0 => r
      1 => g
      2 => b
      _ => b'\xff'
    }
  })
  @image.encode_png(2, 2, rgba)
}

///|
fn p43_pdf_geom(
  x~ : Double = 20.0,
  y~ : Double = 20.0,
  width~ : Double = 60.0,
  height~ : Double = 40.0,
  target~ : String = "",
) -> CustomObjectGeometry {
  { x, y, width, height, rotation: 0.0, target, anchor: "", }
}

///|
fn p43_pdf_scene() -> Json {
  Json([
    Json(
      Map([
        ("op", Json("rect")),
        ("x", Json(0.0)),
        ("y", Json(0.0)),
        ("width", Json(60.0)),
        ("height", Json(40.0)),
        ("fill", Json("#113355")),
      ]),
    ),
  ])
}

///|
fn p43_pdf_expect_fail(
  f : () -> Unit raise @failure.Failure,
  expected_code : String,
) -> Unit raise {
  let code_opt : String? = try {
    f()
    None
  } catch {
    @failure.Failure(code~, ..) => Some(code)
  }
  assert_eq(code_opt, Some(expected_code))
}

///|
fn p43_pdf_objects_len(res : Json) -> Int32 raise {
  guard res is { "objects": Array(items), .. } else {
    fail("missing objects array: \{res.stringify()}")
  }
  items.length()
}

///|
fn p43_certified_pdf() -> Bytes raise {
  let doc = @pdflite.pdf_document_empty()
  doc.set_version(1, 5)
  doc.set_root(1)
  doc.set_trailer_dict(dict([("Root", @syntax.PdfIndirect(1))]))
  doc.add_object_given_number(
    1,
    dict([
      ("Type", tag("Catalog")),
      ("Pages", @syntax.PdfIndirect(2)),
      ("Perms", dict([("DocMDP", @syntax.PdfIndirect(4))])),
    ]),
  )
  doc.add_object_given_number(
    2,
    dict([
      ("Type", tag("Pages")),
      ("Count", @syntax.PdfInteger(1)),
      ("Kids", @syntax.PdfArray([@syntax.PdfIndirect(3)])),
    ]),
  )
  doc.add_object_given_number(
    3,
    dict([
      ("Type", tag("Page")),
      ("Parent", @syntax.PdfIndirect(2)),
      ("MediaBox", pdf_rectangle(0, 0, 300, 200)),
    ]),
  )
  doc.add_object_given_number(
    4,
    dict([
      ("Type", tag("Sig")),
      ("Filter", tag("Adobe.PPKLite")),
      ("SubFilter", tag("adbe.pkcs7.detached")),
      (
        "ByteRange",
        @syntax.PdfArray([
          @syntax.PdfInteger(0),
          @syntax.PdfInteger(10),
          @syntax.PdfInteger(20),
          @syntax.PdfInteger(10),
        ]),
      ),
      ("Contents", @syntax.PdfString(b"\x01\x02\x03\x04")),
    ]),
  )
  @pdflite.pdf_write_document(doc)
}

///|
test "p43 pdf custom objects lifecycle, undo/redo, save/reopen, and redaction cleanup" {
  let base = p40_scanned_pdf(width=300, height=200)
  let session = PdfSession::open(base, PdfBudget::default())
  defer session.close()
  let png1 = p43_pdf_png(b'\xff', b'\x00', b'\x00')
  let png2 = p43_pdf_png(b'\x00', b'\x80', b'\xff')
  let scene = p43_pdf_scene()

  // Insert
  let r1 = session.upsert_custom_object(
    0,
    {
      pluginId: "plugin.stamp",
      ns: "acme.pdf",
      objectId: "stamp-1",
      version: "1.0",
      payloadJson: "{\"tag\":\"DRAFT\"}",
      geometry: p43_pdf_geom(x=20.0, y=20.0, width=60.0, height=40.0),
      vectorScene: Some(scene),
    },
    png1,
  )
  assert_eq(p43_pdf_objects_len(r1), 1)

  // Update
  let _ = session.upsert_custom_object(
    session.revision,
    {
      pluginId: "plugin.stamp",
      ns: "acme.pdf",
      objectId: "stamp-1",
      version: "2.0",
      payloadJson: "{\"tag\":\"FINAL\"}",
      geometry: p43_pdf_geom(x=30.0, y=30.0, width=60.0, height=40.0),
      vectorScene: Some(scene),
    },
    png2,
  )

  // Duplicate creates independent XObject and fresh objectId
  let r3 = session.duplicate_custom_object(
    session.revision,
    "acme.pdf",
    "stamp-1",
    offset_x=100.0,
    offset_y=0.0,
  )
  assert_eq(p43_pdf_objects_len(r3), 2)
  guard r3 is { "object": { "objectId": String(copy_id), .. }, .. } else {
    fail("missing copy_id")
  }
  assert_true(copy_id != "stamp-1")

  // Save & reopen preserves fallback XObject and metadata
  let saved = session.save(session.revision)
  let reopened = PdfSession::open(saved, PdfBudget::default())
  defer reopened.close()
  let listed = reopened.list_custom_objects(ns="acme.pdf")
  assert_eq(p43_pdf_objects_len(listed), 2)
  let catalog = resolve(
    reopened.document,
    @syntax.PdfIndirect(reopened.document.root()),
  )
  assert_true(raw(catalog, "ODCustomObjects") != @syntax.PdfNull)
  let owned = reopened.owned_objects(reopened.pages[0])
  assert_eq(owned.length(), 2)

  // Redaction clears /ODCustomObjects and reports intersecting custom-object
  let probe = @layout.TextProbe::new()
  defer probe.close()
  let region : PdfRedactionRegion = {
    page: reopened.pages[0].id,
    x: 25.0,
    y: 25.0,
    width: 70.0,
    height: 50.0,
  }
  let preview = reopened.preview_redaction(
    reopened.revision,
    [region],
    probe,
    Map([]),
  )
  assert_true(preview.affected.any(a => a.kind == "custom-object"))
  let (redacted_bytes, _) = reopened.export_redaction(
    reopened.revision,
    [region],
    probe,
    Map([]),
  )
  let redacted = PdfSession::open(redacted_bytes, PdfBudget::default())
  defer redacted.close()
  assert_eq(p43_pdf_objects_len(redacted.list_custom_objects()), 0)
  let redacted_catalog = resolve(
    redacted.document,
    @syntax.PdfIndirect(redacted.document.root()),
  )
  assert_eq(raw(redacted_catalog, "ODCustomObjects"), @syntax.PdfNull)

  // Delete both & undo/redo
  let _ = reopened.delete_custom_object(reopened.revision, "acme.pdf", copy_id)
  let _ = reopened.delete_custom_object(
    reopened.revision,
    "acme.pdf",
    "stamp-1",
  )
  assert_eq(p43_pdf_objects_len(reopened.list_custom_objects()), 0)
  let cleaned_bytes = reopened.save(reopened.revision)
  let cleaned = PdfSession::open(cleaned_bytes, PdfBudget::default())
  defer cleaned.close()
  let cleaned_catalog = resolve(
    cleaned.document,
    @syntax.PdfIndirect(cleaned.document.root()),
  )
  assert_eq(raw(cleaned_catalog, "ODCustomObjects"), @syntax.PdfNull)
  assert_eq(cleaned.owned_objects(cleaned.pages[0]).length(), 0)

  ignore(reopened.undo_edit(reopened.revision, false))
  assert_eq(p43_pdf_objects_len(reopened.list_custom_objects()), 1)
  ignore(reopened.undo_edit(reopened.revision, false))
  assert_eq(p43_pdf_objects_len(reopened.list_custom_objects()), 2)
  ignore(reopened.undo_edit(reopened.revision, true))
  assert_eq(p43_pdf_objects_len(reopened.list_custom_objects()), 1)
  ignore(reopened.undo_edit(reopened.revision, true))
  assert_eq(p43_pdf_objects_len(reopened.list_custom_objects()), 0)
}

///|
test "p43 pdf custom objects enforce signature protection, namespace ownership, and atomic validation" {
  let png = p43_pdf_png(b'\x02', b'\x04', b'\x06')
  // Certified/signed PDF refuses edits with protected-content
  let cert_bytes = p43_certified_pdf()
  let cert_session = PdfSession::open(cert_bytes, PdfBudget::default())
  defer cert_session.close()
  p43_pdf_expect_fail(
    () => {
      ignore(
        cert_session.upsert_custom_object(
          cert_session.revision,
          {
            pluginId: "plugin.stamp",
            ns: "acme.pdf",
            objectId: "s1",
            version: "1",
            payloadJson: "{}",
            geometry: p43_pdf_geom(),
            vectorScene: None,
          },
          png,
        ),
      )
    },
    "protected-content",
  )

  let base = p41_base_pdf()
  let session = PdfSession::open(base, PdfBudget::default())
  defer session.close()
  let _ = session.upsert_custom_object(
    0,
    {
      pluginId: "plugin.a",
      ns: "ns.one",
      objectId: "obj-1",
      version: "1",
      payloadJson: "{\"ok\":true}",
      geometry: p43_pdf_geom(),
      vectorScene: None,
    },
    png,
  )
  let rev = session.revision

  p43_pdf_expect_fail(
    () => {
      ignore(
        session.upsert_custom_object(
          rev,
          {
            pluginId: "plugin.b",
            ns: "ns.two",
            objectId: "obj-1",
            version: "2",
            payloadJson: "{}",
            geometry: p43_pdf_geom(),
            vectorScene: None,
          },
          png,
        ),
      )
    },
    "forbidden-operation",
  )
  p43_pdf_expect_fail(
    () => {
      ignore(
        session.upsert_custom_object(
          rev,
          {
            pluginId: "plugin.a",
            ns: "ns.one",
            objectId: "bad-page",
            version: "1",
            payloadJson: "{}",
            geometry: p43_pdf_geom(target="99"),
            vectorScene: None,
          },
          png,
        ),
      )
    },
    "invalid-page",
  )
  p43_pdf_expect_fail(
    () => {
      ignore(
        session.upsert_custom_object(
          rev,
          {
            pluginId: "plugin.a",
            ns: "ns.one",
            objectId: "bad-png",
            version: "1",
            payloadJson: "{}",
            geometry: p43_pdf_geom(),
            vectorScene: None,
          },
          b"bad-png",
        ),
      )
    },
    "invalid-image",
  )
  p43_pdf_expect_fail(
    () => {
      ignore(
        session.upsert_custom_object(
          rev,
          {
            pluginId: "plugin.a",
            ns: "ns.one",
            objectId: "obj-1",
            version: "2",
            payloadJson: "{}",
            geometry: p43_pdf_geom(),
            vectorScene: Some(
              Json([Json(Map([("op", Json("script")), ("x", Json(0))]))]),
            ),
          },
          png,
        ),
      )
    },
    "invalid-operation",
  )
  p43_pdf_expect_fail(
    () => {
      ignore(
        session.upsert_custom_object(
          rev,
          {
            pluginId: "plugin.a",
            ns: "ns.one",
            objectId: "obj-1",
            version: "2",
            payloadJson: "\"" + "p".repeat(262145) + "\"",
            geometry: p43_pdf_geom(),
            vectorScene: None,
          },
          png,
        ),
      )
    },
    "limit-exceeded",
  )

  assert_eq(session.revision, rev)
  assert_eq(p43_pdf_objects_len(session.list_custom_objects()), 1)
}
