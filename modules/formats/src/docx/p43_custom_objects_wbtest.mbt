///|
fn p43_docx_png(r : Byte, g : Byte, b : Byte) -> Bytes raise @failure.Failure {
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
fn p43_docx_geom(
  x~ : Double = 10.0,
  y~ : Double = 20.0,
  width~ : Double = 120.0,
  height~ : Double = 80.0,
) -> CustomObjectGeometry {
  { x, y, width, height, rotation: 0.0, target: "", anchor: "", }
}

///|
fn p43_docx_scene() -> Json {
  Json([
    Json(
      Map([
        ("op", Json("rect")),
        ("x", Json(0.0)),
        ("y", Json(0.0)),
        ("width", Json(120.0)),
        ("height", Json(80.0)),
        ("fill", Json("#112233")),
        ("stroke", Json("#abcdef")),
        ("strokeWidth", Json(1.5)),
      ]),
    ),
    Json(
      Map([
        ("op", Json("group")),
        ("x", Json(4.0)),
        ("y", Json(4.0)),
        (
          "children",
          Json([
            Json(
              Map([
                ("op", Json("circle")),
                ("cx", Json(12.0)),
                ("cy", Json(12.0)),
                ("r", Json(8.0)),
                ("fill", Json("#00ff88")),
              ]),
            ),
            Json(
              Map([
                ("op", Json("line")),
                ("x1", Json(0.0)),
                ("y1", Json(0.0)),
                ("x2", Json(20.0)),
                ("y2", Json(20.0)),
                ("stroke", Json("#fff")),
              ]),
            ),
            Json(
              Map([
                ("op", Json("path")),
                ("d", Json("M 0 0 L 10 10 Z")),
                ("stroke", Json("#222222")),
              ]),
            ),
            Json(
              Map([
                ("op", Json("text")),
                ("text", Json("Chart")),
                ("x", Json(5.0)),
                ("y", Json(15.0)),
                ("fontSize", Json(12.0)),
                ("fill", Json("#000000")),
              ]),
            ),
          ]),
        ),
      ]),
    ),
  ])
}

///|
fn p43_docx_expect_fail(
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
fn p43_docx_objects_len(res : Json) -> Int32 raise {
  guard res is { "objects": Array(items), .. } else {
    fail("missing objects array: \{res.stringify()}")
  }
  items.length()
}

///|
test "p43 docx custom objects lifecycle, undo/redo, save/reopen, and orphan cleanup" {
  let session = p33_build_docx("<w:p><w:r><w:t>Hello</w:t></w:r></w:p>")
  defer session.close()
  let png1 = p43_docx_png(b'\xff', b'\x00', b'\x00')
  let png2 = p43_docx_png(b'\x00', b'\x00', b'\xff')
  let scene = p43_docx_scene()

  // Insert
  let r1 = session.upsert_custom_object(
    0,
    {
      pluginId: "plugin.chart",
      ns: "acme.charts",
      objectId: "obj-1",
      version: "1.0.0",
      payloadJson: "{\"series\":[1,2,3]}",
      geometry: p43_docx_geom(),
      vectorScene: Some(scene),
    },
    png1,
  )
  assert_eq(p43_docx_objects_len(r1), 1)
  guard r1 is { "object": { "mediaPart": String(media1), .. }, .. } else {
    fail("missing mediaPart")
  }
  assert_true(media1.has_prefix("word/media/custom_obj_"))

  // Update / move / resize
  let r2 = session.upsert_custom_object(
    session.current_revision(),
    {
      pluginId: "plugin.chart",
      ns: "acme.charts",
      objectId: "obj-1",
      version: "1.1.0",
      payloadJson: "{\"series\":[4,5,6]}",
      geometry: p43_docx_geom(x=30.0, y=40.0, width=200.0, height=100.0),
      vectorScene: Some(scene),
    },
    png2,
  )
  assert_eq(p43_docx_objects_len(r2), 1)
  guard r2 is { "object": { "mediaPart": String(media2), .. }, .. } else {
    fail("missing updated mediaPart")
  }
  assert_true(media2 != media1)
  let after_update = Session::open(session.save(), @archive.Budget::default())
  assert_true(after_update.opc.names.contains(media2.to_lower()))
  assert_false(after_update.opc.names.contains(media1.to_lower()))
  after_update.close()

  // Duplicate generates fresh objectId
  let r3 = session.duplicate_custom_object(
    session.current_revision(),
    "acme.charts",
    "obj-1",
    offset_x=15.0,
    offset_y=10.0,
  )
  assert_eq(p43_docx_objects_len(r3), 2)
  guard r3
    is {
      "object": {
        "objectId": String(copy_id),
        "mediaPart": String(copy_media),
        ..
      },
      ..
    } else {
    fail("missing duplicate info")
  }
  assert_true(copy_id != "obj-1")
  assert_true(copy_media != media2)

  // Save & reopen preserves fallback drawing + payload + vectorScene
  let saved = session.save()
  let reopened = Session::open(saved, @archive.Budget::default())
  defer reopened.close()
  let listed = reopened.list_custom_objects(ns="acme.charts")
  assert_eq(p43_docx_objects_len(listed), 2)
  guard listed is { "objects": Array(objs), .. } else { fail("bad list") }
  assert_true(
    objs.any(o => {
      o
      is {
        "objectId": String("obj-1"),
        "payloadJson": String("{\"series\":[4,5,6]}"),
        "vectorScene": Array(_),
        ..
      }
    }),
  )
  // Saved package has fallback drawing and both active media parts
  assert_true(reopened.opc.names.contains(media2.to_lower()))
  assert_true(reopened.opc.names.contains(copy_media.to_lower()))
  let has_drawing = reopened
    .document()
    .nodes()
    .any(n => n.uri == word_uri && n.name == "drawing")
  assert_true(has_drawing)

  // Delete both and verify orphan cleanup on save/reopen + undo/redo
  let _ = reopened.delete_custom_object(
    reopened.current_revision(),
    "acme.charts",
    copy_id,
  )
  let _ = reopened.delete_custom_object(
    reopened.current_revision(),
    "acme.charts",
    "obj-1",
  )
  assert_eq(p43_docx_objects_len(reopened.list_custom_objects()), 0)
  let cleaned_bytes = reopened.save()
  let cleaned = Session::open(cleaned_bytes, @archive.Budget::default())
  defer cleaned.close()
  assert_false(cleaned.opc.names.contains(media2.to_lower()))
  assert_false(cleaned.opc.names.contains(copy_media.to_lower()))
  assert_false(cleaned.opc.names.contains(custom_obj_part.to_lower()))
  assert_false(
    cleaned
    .document()
    .nodes()
    .any(n => n.uri == word_uri && n.name == "drawing"),
  )

  // Undo & redo on reopened session restores objects and metadata
  ignore(reopened.undo_edit(reopened.current_revision()))
  assert_eq(p43_docx_objects_len(reopened.list_custom_objects()), 1)
  ignore(reopened.undo_edit(reopened.current_revision()))
  assert_eq(p43_docx_objects_len(reopened.list_custom_objects()), 2)
  ignore(reopened.redo_edit(reopened.current_revision()))
  assert_eq(p43_docx_objects_len(reopened.list_custom_objects()), 1)
  ignore(reopened.redo_edit(reopened.current_revision()))
  assert_eq(p43_docx_objects_len(reopened.list_custom_objects()), 0)
}

///|
test "p43 docx custom objects enforce namespace ownership and atomic validation" {
  let session = p33_build_docx("<w:p><w:r><w:t>Guard</w:t></w:r></w:p>")
  defer session.close()
  let png = p43_docx_png(b'\x10', b'\x20', b'\x30')
  let _ = session.upsert_custom_object(
    0,
    {
      pluginId: "plugin.a",
      ns: "ns.alpha",
      objectId: "shared-id",
      version: "1",
      payloadJson: "{\"ok\":true}",
      geometry: p43_docx_geom(),
      vectorScene: None,
    },
    png,
  )
  let rev = session.current_revision()

  // Cross-namespace upsert/delete/duplicate rejected
  p43_docx_expect_fail(
    () => {
      ignore(
        session.upsert_custom_object(
          rev,
          {
            pluginId: "plugin.b",
            ns: "ns.beta",
            objectId: "shared-id",
            version: "2",
            payloadJson: "{}",
            geometry: p43_docx_geom(),
            vectorScene: None,
          },
          png,
        ),
      )
    },
    "forbidden-operation",
  )
  p43_docx_expect_fail(
    () => ignore(session.delete_custom_object(rev, "ns.beta", "shared-id")),
    "forbidden-operation",
  )
  p43_docx_expect_fail(
    () => ignore(session.duplicate_custom_object(rev, "ns.beta", "shared-id")),
    "forbidden-operation",
  )

  // Invalid PNG rejected atomically
  p43_docx_expect_fail(
    () => {
      ignore(
        session.upsert_custom_object(
          rev,
          {
            pluginId: "plugin.a",
            ns: "ns.alpha",
            objectId: "bad-png",
            version: "1",
            payloadJson: "{}",
            geometry: p43_docx_geom(),
            vectorScene: None,
          },
          b"not-a-png",
        ),
      )
    },
    "invalid-image",
  )

  // Invalid vectorScene (script / URL / disallowed op / deep nesting) rejected
  let bad_scenes : Array[Json] = [
    Json([Json(Map([("op", Json("script")), ("code", Json("alert(1)"))]))]),
    Json([
      Json(
        Map([
          ("op", Json("text")),
          ("text", Json("javascript:alert(1)")),
          ("x", Json(0)),
          ("y", Json(0)),
        ]),
      ),
    ]),
    Json([
      Json(
        Map([
          ("op", Json("rect")),
          ("x", Json(0)),
          ("y", Json(0)),
          ("width", Json(10)),
          ("height", Json(10)),
          ("fill", Json("red")),
        ]),
      ),
    ]),
    Json([
      Json(
        Map([
          ("op", Json("path")),
          ("d", Json("M 0 0 url(https://evil.example/x)")),
        ]),
      ),
    ]),
  ]
  for bad in bad_scenes {
    p43_docx_expect_fail(
      () => {
        ignore(
          session.upsert_custom_object(
            rev,
            {
              pluginId: "plugin.a",
              ns: "ns.alpha",
              objectId: "shared-id",
              version: "2",
              payloadJson: "{\"mutated\":true}",
              geometry: p43_docx_geom(),
              vectorScene: Some(bad),
            },
            png,
          ),
        )
      },
      "invalid-operation",
    )
  }

  // Deep nesting > 8 rejected
  let mut nested = Json([
    Json(
      Map([
        ("op", Json("rect")),
        ("x", Json(0)),
        ("y", Json(0)),
        ("width", Json(1)),
        ("height", Json(1)),
      ]),
    ),
  ])
  for _ in 0..<9 {
    nested = Json([Json(Map([("op", Json("group")), ("children", nested)]))])
  }
  p43_docx_expect_fail(
    () => {
      ignore(
        session.upsert_custom_object(
          rev,
          {
            pluginId: "plugin.a",
            ns: "ns.alpha",
            objectId: "shared-id",
            version: "2",
            payloadJson: "{}",
            geometry: p43_docx_geom(),
            vectorScene: Some(nested),
          },
          png,
        ),
      )
    },
    "limit-exceeded",
  )

  // Oversized payloadJson (> 262144 bytes) rejected
  let big_payload = "\"" + "a".repeat(262145) + "\""
  p43_docx_expect_fail(
    () => {
      ignore(
        session.upsert_custom_object(
          rev,
          {
            pluginId: "plugin.a",
            ns: "ns.alpha",
            objectId: "shared-id",
            version: "2",
            payloadJson: big_payload,
            geometry: p43_docx_geom(),
            vectorScene: None,
          },
          png,
        ),
      )
    },
    "limit-exceeded",
  )

  // State & revision completely untouched
  assert_eq(session.current_revision(), rev)
  let listed = session.list_custom_objects()
  assert_eq(p43_docx_objects_len(listed), 1)
  guard listed is { "objects": [obj], .. } else { fail("unexpected list") }
  guard obj
    is {
      "namespace": String("ns.alpha"),
      "payloadJson": String("{\"ok\":true}"),
      ..
    } else {
    fail("existing object was corrupted: \{obj.stringify()}")
  }
}
