///|
fn p43_xlsx_png(r : Byte, g : Byte, b : Byte) -> Bytes raise @failure.Failure {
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
fn p43_xlsx_geom(
  x~ : Double = 4.0,
  y~ : Double = 6.0,
  width~ : Double = 120.0,
  height~ : Double = 80.0,
  target~ : String = "",
  anchor~ : String = "B2",
) -> CustomObjectGeometry {
  { x, y, width, height, rotation: 0.0, target, anchor, }
}

///|
fn p43_xlsx_scene() -> Json {
  Json([
    Json(
      Map([
        ("op", Json("rect")),
        ("x", Json(0.0)),
        ("y", Json(0.0)),
        ("width", Json(120.0)),
        ("height", Json(80.0)),
        ("fill", Json("#224466")),
      ]),
    ),
    Json(
      Map([
        ("op", Json("text")),
        ("text", Json("KPI")),
        ("x", Json(10.0)),
        ("y", Json(20.0)),
        ("fill", Json("#ffffff")),
      ]),
    ),
  ])
}

///|
fn p43_xlsx_expect_fail(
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
fn p43_xlsx_objects_len(res : Json) -> Int32 raise {
  guard res is { "objects": Array(items), .. } else {
    fail("missing objects array: \{res.stringify()}")
  }
  items.length()
}

///|
test "p43 xlsx custom objects lifecycle, undo/redo, save/reopen, and orphan cleanup" {
  let s1_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\">" +
    "<sheetFormatPr defaultRowHeight=\"15\" defaultColWidth=\"8\"/>" +
    "<sheetData><row r=\"1\"><c r=\"A1\"><v>10</v></c></row></sheetData></worksheet>"
  let wb_bytes = wb_p33_p34_build_zip([
    ("xl/worksheets/sheet1.xml", "Main", s1_xml),
  ])
  let session = Session::open(wb_bytes, @archive.Budget::default())
  defer session.close()
  let png1 = p43_xlsx_png(b'\xee', b'\x33', b'\x11')
  let png2 = p43_xlsx_png(b'\x11', b'\x88', b'\xee')
  let scene = p43_xlsx_scene()

  // Insert
  let r1 = session.upsert_custom_object(
    0,
    {
      pluginId: "plugin.kpi",
      ns: "acme.sheets",
      objectId: "kpi-1",
      version: "1.0",
      payloadJson: "{\"value\":42}",
      geometry: p43_xlsx_geom(target="Main", anchor="C3"),
      vectorScene: Some(scene),
    },
    png1,
  )
  assert_eq(p43_xlsx_objects_len(r1), 1)
  guard r1 is { "object": { "mediaPart": String(media1), .. }, .. } else {
    fail("missing media1")
  }
  assert_true(media1.has_prefix("xl/media/custom_obj_"))

  // Update
  let r2 = session.upsert_custom_object(
    session.current_revision(),
    {
      pluginId: "plugin.kpi",
      ns: "acme.sheets",
      objectId: "kpi-1",
      version: "2.0",
      payloadJson: "{\"value\":99}",
      geometry: p43_xlsx_geom(
        x=12.0,
        y=16.0,
        width=180.0,
        height=90.0,
        target="Main",
        anchor="D4",
      ),
      vectorScene: Some(scene),
    },
    png2,
  )
  assert_eq(p43_xlsx_objects_len(r2), 1)
  guard r2 is { "object": { "mediaPart": String(media2), .. }, .. } else {
    fail("missing media2")
  }
  assert_true(media2 != media1)
  let after_update = Session::open(session.save(), @archive.Budget::default())
  assert_true(after_update.opc.names.contains(media2.to_lower()))
  assert_false(after_update.opc.names.contains(media1.to_lower()))
  after_update.close()

  // Duplicate
  let r3 = session.duplicate_custom_object(
    session.current_revision(),
    "acme.sheets",
    "kpi-1",
    offset_x=10.0,
    offset_y=10.0,
  )
  assert_eq(p43_xlsx_objects_len(r3), 2)
  guard r3
    is {
      "object": {
        "objectId": String(copy_id),
        "mediaPart": String(copy_media),
        ..
      },
      ..
    } else {
    fail("missing duplicate")
  }
  assert_true(copy_id != "kpi-1")
  assert_true(copy_media != media2)

  // Save & reopen
  let saved = session.save()
  let reopened = Session::open(saved, @archive.Budget::default())
  defer reopened.close()
  let listed = reopened.list_custom_objects(ns="acme.sheets")
  assert_eq(p43_xlsx_objects_len(listed), 2)
  assert_true(reopened.opc.names.contains(media2.to_lower()))
  assert_true(reopened.opc.names.contains(copy_media.to_lower()))
  guard reopened.picture_drawing(reopened.sheets[0]) is Some((draw_part, _)) else {
    fail("missing sheet drawing after reopen")
  }
  let has_pic = reopened
    .part_xml(draw_part)
    .nodes()
    .any(n => n.uri == picture_uri && n.name == "pic")
  assert_true(has_pic)

  // Delete both & verify orphan cleanup on save/reopen
  let _ = reopened.delete_custom_object(
    reopened.current_revision(),
    "acme.sheets",
    copy_id,
  )
  let _ = reopened.delete_custom_object(
    reopened.current_revision(),
    "acme.sheets",
    "kpi-1",
  )
  let cleaned_bytes = reopened.save()
  let cleaned = Session::open(cleaned_bytes, @archive.Budget::default())
  defer cleaned.close()
  assert_false(cleaned.opc.names.contains(media2.to_lower()))
  assert_false(cleaned.opc.names.contains(copy_media.to_lower()))
  assert_false(cleaned.opc.names.contains(custom_obj_part.to_lower()))
  if cleaned.picture_drawing(cleaned.sheets[0]) is Some((dp, _)) {
    assert_false(
      cleaned
      .part_xml(dp)
      .nodes()
      .any(n => n.uri == picture_uri && n.name == "pic"),
    )
  }

  // Undo & redo
  ignore(reopened.undo(reopened.current_revision()))
  assert_eq(p43_xlsx_objects_len(reopened.list_custom_objects()), 1)
  ignore(reopened.undo(reopened.current_revision()))
  assert_eq(p43_xlsx_objects_len(reopened.list_custom_objects()), 2)
  ignore(reopened.undo(reopened.current_revision(), redo=true))
  assert_eq(p43_xlsx_objects_len(reopened.list_custom_objects()), 1)
  ignore(reopened.undo(reopened.current_revision(), redo=true))
  assert_eq(p43_xlsx_objects_len(reopened.list_custom_objects()), 0)
}

///|
test "p43 xlsx custom objects reject cross-namespace, missing sheet, bad png/scene/payload" {
  let s1_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\">" +
    "<sheetFormatPr defaultRowHeight=\"15\" defaultColWidth=\"8\"/>" +
    "<sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c></row></sheetData></worksheet>"
  let wb_bytes = wb_p33_p34_build_zip([
    ("xl/worksheets/sheet1.xml", "Main", s1_xml),
  ])
  let session = Session::open(wb_bytes, @archive.Budget::default())
  defer session.close()
  let png = p43_xlsx_png(b'\x05', b'\x06', b'\x07')
  let _ = session.upsert_custom_object(
    0,
    {
      pluginId: "plugin.a",
      ns: "ns.one",
      objectId: "kpi-a",
      version: "1",
      payloadJson: "{\"ok\":1}",
      geometry: p43_xlsx_geom(),
      vectorScene: None,
    },
    png,
  )
  let rev = session.current_revision()

  p43_xlsx_expect_fail(
    () => {
      ignore(
        session.upsert_custom_object(
          rev,
          {
            pluginId: "plugin.b",
            ns: "ns.two",
            objectId: "kpi-a",
            version: "2",
            payloadJson: "{}",
            geometry: p43_xlsx_geom(),
            vectorScene: None,
          },
          png,
        ),
      )
    },
    "forbidden-operation",
  )
  p43_xlsx_expect_fail(
    () => {
      ignore(
        session.upsert_custom_object(
          rev,
          {
            pluginId: "plugin.a",
            ns: "ns.one",
            objectId: "missing-sheet",
            version: "1",
            payloadJson: "{}",
            geometry: p43_xlsx_geom(target="NoSuchSheet"),
            vectorScene: None,
          },
          png,
        ),
      )
    },
    "invalid-operation",
  )
  p43_xlsx_expect_fail(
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
            geometry: p43_xlsx_geom(),
            vectorScene: None,
          },
          b"invalid",
        ),
      )
    },
    "invalid-image",
  )
  p43_xlsx_expect_fail(
    () => {
      ignore(
        session.upsert_custom_object(
          rev,
          {
            pluginId: "plugin.a",
            ns: "ns.one",
            objectId: "kpi-a",
            version: "2",
            payloadJson: "{}",
            geometry: p43_xlsx_geom(),
            vectorScene: Some(
              Json([Json(Map([("op", Json("script")), ("js", Json("1"))]))]),
            ),
          },
          png,
        ),
      )
    },
    "invalid-operation",
  )
  p43_xlsx_expect_fail(
    () => {
      ignore(
        session.upsert_custom_object(
          rev,
          {
            pluginId: "plugin.a",
            ns: "ns.one",
            objectId: "kpi-a",
            version: "2",
            payloadJson: "\"" + "x".repeat(262145) + "\"",
            geometry: p43_xlsx_geom(),
            vectorScene: None,
          },
          png,
        ),
      )
    },
    "limit-exceeded",
  )

  assert_eq(session.current_revision(), rev)
  assert_eq(p43_xlsx_objects_len(session.list_custom_objects()), 1)
}
