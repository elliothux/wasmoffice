///|
fn p43_pptx_png(r : Byte, g : Byte, b : Byte) -> Bytes raise @failure.Failure {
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
fn p43_pptx_geom(
  x~ : Double = 10.0,
  y~ : Double = 20.0,
  width~ : Double = 120.0,
  height~ : Double = 80.0,
  target~ : String = "",
) -> CustomObjectGeometry {
  { x, y, width, height, rotation: 0.0, target, anchor: "", }
}

///|
fn p43_pptx_scene() -> Json {
  Json([
    Json(
      Map([
        ("op", Json("rect")),
        ("x", Json(0.0)),
        ("y", Json(0.0)),
        ("width", Json(100.0)),
        ("height", Json(60.0)),
        ("fill", Json("#334455")),
      ]),
    ),
  ])
}

///|
fn p43_pptx_expect_fail(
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
fn p43_pptx_objects_len(res : Json) -> Int32 raise {
  guard res is { "objects": Array(items), .. } else {
    fail("missing objects array: \{res.stringify()}")
  }
  items.length()
}

///|
test "p43 pptx custom objects lifecycle, undo/redo, save/reopen, and orphan cleanup" {
  let deck = p33_make_base_deck("")
  let session = Session::open(deck, @archive.Budget::default())
  defer session.close()
  let png1 = p43_pptx_png(b'\xff', b'\x22', b'\x00')
  let png2 = p43_pptx_png(b'\x00', b'\xaa', b'\xff')
  let scene = p43_pptx_scene()

  // Insert
  let r1 = session.upsert_custom_object(
    0,
    {
      pluginId: "plugin.deck",
      ns: "acme.slides",
      objectId: "card-1",
      version: "1.0",
      payloadJson: "{\"label\":\"Q1\"}",
      geometry: p43_pptx_geom(target="0"),
      vectorScene: Some(scene),
    },
    png1,
  )
  assert_eq(p43_pptx_objects_len(r1), 1)
  guard r1 is { "object": { "mediaPart": String(media1), .. }, .. } else {
    fail("missing mediaPart")
  }
  assert_true(media1.has_prefix("ppt/media/custom_obj_"))

  // Update
  let r2 = session.upsert_custom_object(
    session.current_revision(),
    {
      pluginId: "plugin.deck",
      ns: "acme.slides",
      objectId: "card-1",
      version: "1.1",
      payloadJson: "{\"label\":\"Q2\"}",
      geometry: p43_pptx_geom(x=50.0, y=60.0, width=160.0, height=90.0),
      vectorScene: Some(scene),
    },
    png2,
  )
  assert_eq(p43_pptx_objects_len(r2), 1)
  guard r2 is { "object": { "mediaPart": String(media2), .. }, .. } else {
    fail("missing media2")
  }
  assert_true(media2 != media1)
  let after_update = Session::open(
    session.save(session.current_revision()),
    @archive.Budget::default(),
  )
  assert_true(after_update.opc.names.contains(media2.to_lower()))
  assert_false(after_update.opc.names.contains(media1.to_lower()))
  after_update.close()

  // Duplicate
  let r3 = session.duplicate_custom_object(
    session.current_revision(),
    "acme.slides",
    "card-1",
    offset_x=20.0,
    offset_y=20.0,
  )
  assert_eq(p43_pptx_objects_len(r3), 2)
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
  assert_true(copy_id != "card-1")
  assert_true(copy_media != media2)

  // Save & reopen
  let saved = session.save(session.current_revision())
  let reopened = Session::open(saved, @archive.Budget::default())
  defer reopened.close()
  let listed = reopened.list_custom_objects(ns="acme.slides")
  assert_eq(p43_pptx_objects_len(listed), 2)
  assert_true(reopened.opc.names.contains(media2.to_lower()))
  assert_true(reopened.opc.names.contains(copy_media.to_lower()))
  let has_pic = reopened.slides[0].tree.document
    .nodes()
    .any(n => n.uri == presentation_uri && n.name == "pic")
  assert_true(has_pic)

  // Delete both & check orphan cleanup on save/reopen
  let _ = reopened.delete_custom_object(
    reopened.current_revision(),
    "acme.slides",
    copy_id,
  )
  let _ = reopened.delete_custom_object(
    reopened.current_revision(),
    "acme.slides",
    "card-1",
  )
  let cleaned_bytes = reopened.save(reopened.current_revision())
  let cleaned = Session::open(cleaned_bytes, @archive.Budget::default())
  defer cleaned.close()
  assert_false(cleaned.opc.names.contains(media2.to_lower()))
  assert_false(cleaned.opc.names.contains(copy_media.to_lower()))
  assert_false(cleaned.opc.names.contains(custom_obj_part.to_lower()))
  assert_false(
    cleaned.slides[0].tree.document
    .nodes()
    .any(n => n.uri == presentation_uri && n.name == "pic"),
  )

  // Undo & redo
  ignore(reopened.undo(reopened.current_revision()))
  assert_eq(p43_pptx_objects_len(reopened.list_custom_objects()), 1)
  ignore(reopened.undo(reopened.current_revision()))
  assert_eq(p43_pptx_objects_len(reopened.list_custom_objects()), 2)
  ignore(reopened.undo(reopened.current_revision(), redo=true))
  assert_eq(p43_pptx_objects_len(reopened.list_custom_objects()), 1)
  ignore(reopened.undo(reopened.current_revision(), redo=true))
  assert_eq(p43_pptx_objects_len(reopened.list_custom_objects()), 0)
}

///|
test "p43 pptx custom objects reject cross-namespace, missing slide, bad png/scene/payload" {
  let deck = p33_make_base_deck("")
  let session = Session::open(deck, @archive.Budget::default())
  defer session.close()
  let png = p43_pptx_png(b'\x01', b'\x02', b'\x03')
  let _ = session.upsert_custom_object(
    0,
    {
      pluginId: "plugin.a",
      ns: "ns.one",
      objectId: "obj-x",
      version: "1",
      payloadJson: "{\"v\":1}",
      geometry: p43_pptx_geom(),
      vectorScene: None,
    },
    png,
  )
  let rev = session.current_revision()

  p43_pptx_expect_fail(
    () => {
      ignore(
        session.upsert_custom_object(
          rev,
          {
            pluginId: "plugin.b",
            ns: "ns.two",
            objectId: "obj-x",
            version: "2",
            payloadJson: "{}",
            geometry: p43_pptx_geom(),
            vectorScene: None,
          },
          png,
        ),
      )
    },
    "forbidden-operation",
  )
  p43_pptx_expect_fail(
    () => {
      ignore(
        session.upsert_custom_object(
          rev,
          {
            pluginId: "plugin.a",
            ns: "ns.one",
            objectId: "missing-slide",
            version: "1",
            payloadJson: "{}",
            geometry: p43_pptx_geom(target="ppt/slides/slide99.xml"),
            vectorScene: None,
          },
          png,
        ),
      )
    },
    "invalid-operation",
  )
  p43_pptx_expect_fail(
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
            geometry: p43_pptx_geom(),
            vectorScene: None,
          },
          b"\x89PNGbad",
        ),
      )
    },
    "invalid-image",
  )
  p43_pptx_expect_fail(
    () => {
      ignore(
        session.upsert_custom_object(
          rev,
          {
            pluginId: "plugin.a",
            ns: "ns.one",
            objectId: "obj-x",
            version: "2",
            payloadJson: "{}",
            geometry: p43_pptx_geom(),
            vectorScene: Some(
              Json([
                Json(Map([("op", Json("iframe")), ("src", Json("https://x"))])),
              ]),
            ),
          },
          png,
        ),
      )
    },
    "invalid-operation",
  )
  p43_pptx_expect_fail(
    () => {
      ignore(
        session.upsert_custom_object(
          rev,
          {
            pluginId: "plugin.a",
            ns: "ns.one",
            objectId: "obj-x",
            version: "2",
            payloadJson: "\"" + "z".repeat(262145) + "\"",
            geometry: p43_pptx_geom(),
            vectorScene: None,
          },
          png,
        ),
      )
    },
    "limit-exceeded",
  )

  assert_eq(session.current_revision(), rev)
  assert_eq(p43_pptx_objects_len(session.list_custom_objects()), 1)
}
