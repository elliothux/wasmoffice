///|
test "p43.3 cache invalidation, persistent cache opt-in, deterministic replay, and undo" {
  let xml = p43_sheet_xml(
    "<row r=\"1\"><c r=\"A1\"><v>10</v></c><c r=\"B1\"><f>DBL(A1)</f></c></row>",
  )
  let s = p43_open_sheet(xml)
  defer s.close()
  ignore(
    s.register_functions([
      p43_spec("acme", "DBL", version="1.0.0", allow_persistent_cache=true),
    ]),
  )
  assert_eq(
    s.udf_cell_status("xl/worksheets/sheet1.xml", "B1"),
    Some("uncalculated"),
  )

  let r1 = s.recalculate(0)
  let (rev, sid, gen, calls) = p43_calls(r1)
  let cid = p43_call_field(calls[0], "callId")
  let ckey = p43_call_field(calls[0], "cacheKey")
  ignore(
    s.resume_udf_calculation(
      rev,
      gen,
      [{ callId: cid, result: ScalarResult(Number(20)), }],
      session_id=Some(sid),
    ),
  )
  assert_eq(
    s.udf_cell_status("xl/worksheets/sheet1.xml", "B1"),
    Some("valid-cache"),
  )

  // Repeated recalculate reuses valid non-volatile cache without triggering udf-required.
  let cached_recalc = s.recalculate(1)
  assert_true(cached_recalc is { "revision": Number(2.0, ..), .. })

  // Save with host allowPersistentCache: false strips cached value even though func allows it.
  let stripped_bytes = s.save()
  let reopened_stripped = Session::open(
    stripped_bytes,
    @archive.Budget::default(),
  )
  defer reopened_stripped.close()
  p43_assert_cell(reopened_stripped, "B1", Blank)
  assert_eq(
    reopened_stripped.udf_cell_status("xl/worksheets/sheet1.xml", "B1"),
    None,
  )
  ignore(
    reopened_stripped.register_functions([
      p43_spec("acme", "DBL", version="1.0.0", allow_persistent_cache=true),
    ]),
  )
  assert_eq(
    reopened_stripped.udf_cell_status("xl/worksheets/sheet1.xml", "B1"),
    Some("uncalculated"),
  )

  // Save with host allowPersistentCache: true AND func allowPersistentCache: true persists value.
  ignore(s.set_udf_cache_policy(allow_persistent_cache=Some(true)))
  let persisted_bytes = s.save()
  let reopened_persisted = Session::open(
    persisted_bytes,
    @archive.Budget::default(),
  )
  defer reopened_persisted.close()
  p43_assert_cell(reopened_persisted, "B1", Number(20))
  ignore(
    reopened_persisted.register_functions([
      p43_spec("acme", "DBL", version="1.0.0", allow_persistent_cache=true),
    ]),
  )
  assert_eq(
    reopened_persisted.udf_cell_status("xl/worksheets/sheet1.xml", "B1"),
    Some("stale-cache"),
  )

  // Deterministic replay by cacheKey on reopened session completes without suspending.
  let replayed = reopened_persisted.recalculate(
    0,
    replay_udf_inputs=Some([
      { callId: None, cacheKey: Some(ckey), result: ScalarResult(Number(20)), },
    ]),
  )
  assert_true(replayed is { "revision": Number(1.0, ..), .. })
  p43_assert_cell(reopened_persisted, "B1", Number(20))

  // Missing replay input fails instead of triggering external evaluation.
  ignore(
    reopened_persisted.set_udf_cache_policy(model_config_hash=Some("model-v2")),
  )
  assert_eq(
    reopened_persisted.udf_cell_status("xl/worksheets/sheet1.xml", "B1"),
    Some("stale-cache"),
  )
  assert_true(
    p43_expect_err(
      () => {
        ignore(
          reopened_persisted.recalculate(
            1,
            replay_udf_inputs=Some([
              {
                callId: None,
                cacheKey: Some("other-key"),
                result: ScalarResult(Number(99)),
              },
            ]),
          ),
        )
      },
      expected_code="invalid-operation",
    ),
  )

  // Invalidation on permissionScope change.
  ignore(s.set_udf_cache_policy(permission_scope=Some("tenant-b")))
  assert_eq(
    s.udf_cell_status("xl/worksheets/sheet1.xml", "B1"),
    Some("stale-cache"),
  )
  ignore(s.set_udf_cache_policy(permission_scope=Some("")))
  assert_eq(
    s.udf_cell_status("xl/worksheets/sheet1.xml", "B1"),
    Some("valid-cache"),
  )

  // Invalidation on function version change.
  ignore(s.unregister_functions(names=Some(["DBL"])))
  assert_eq(
    s.udf_cell_status("xl/worksheets/sheet1.xml", "B1"),
    Some("stale-cache"),
  )
  ignore(
    s.register_functions([
      p43_spec("acme", "DBL", version="2.0.0", allow_persistent_cache=true),
    ]),
  )
  assert_eq(
    s.udf_cell_status("xl/worksheets/sheet1.xml", "B1"),
    Some("stale-cache"),
  )

  // Replace edit pauses when upstream dependency changes; cancel leaves A1 unchanged.
  let edit_pause = s.replace(2, "xl/worksheets/sheet1.xml", "A1", [["25"]])
  let (erev, esid, egen, ecalls) = p43_calls(edit_pause)
  p43_assert_cell(s, "A1", Number(10))
  ignore(s.cancel_udf_calculation(erev, egen, session_id=Some(esid)))
  p43_assert_cell(s, "A1", Number(10))
  // Replay on replace commits both A1 and B1 atomically.
  let _ = ecalls
  let edit_pause2 = s.replace(2, "xl/worksheets/sheet1.xml", "A1", [["25"]])
  let (_, _, _, ecalls2) = p43_calls(edit_pause2)
  let edit_key = p43_call_field(ecalls2[0], "cacheKey")
  ignore(s.cancel_udf_calculation(2, egen + 1))
  ignore(
    s.replace(
      2,
      "xl/worksheets/sheet1.xml",
      "A1",
      [["25"]],
      replay_udf_inputs=Some([
        {
          callId: None,
          cacheKey: Some(edit_key),
          result: ScalarResult(Number(50)),
        },
      ]),
    ),
  )
  p43_assert_cell(s, "A1", Number(25))
  p43_assert_cell(s, "B1", Number(50))
  // Undo restores previous A1 and clears cell cache status.
  ignore(s.undo(3))
  p43_assert_cell(s, "A1", Number(10))
  assert_eq(
    s.udf_cell_status("xl/worksheets/sheet1.xml", "B1"),
    Some("stale-cache"),
  )
}

///|
test "p43.3 volatile UDF never stays valid-cache and func allowPersistentCache false strips save" {
  let xml = p43_sheet_xml(
    "<row r=\"1\"><c r=\"A1\"><v>5</v></c><c r=\"B1\"><f>VOLFN(A1)</f></c></row>",
  )
  let s = p43_open_sheet(xml)
  defer s.close()
  ignore(s.set_udf_cache_policy(allow_persistent_cache=Some(true)))
  ignore(
    s.register_functions([
      p43_spec("acme", "VOLFN", is_volatile=true, allow_persistent_cache=false),
    ]),
  )
  let r1 = s.recalculate(0)
  let (rev, sid, gen, c1) = p43_calls(r1)
  ignore(
    s.resume_udf_calculation(
      rev,
      gen,
      [
        {
          callId: p43_call_field(c1[0], "callId"),
          result: ScalarResult(Number(15)),
        },
      ],
      session_id=Some(sid),
    ),
  )
  p43_assert_cell(s, "B1", Number(15))
  assert_eq(
    s.udf_cell_status("xl/worksheets/sheet1.xml", "B1"),
    Some("stale-cache"),
  )
  // Volatile UDF must request fresh evaluation on next recalculate.
  let r2 = s.recalculate(1)
  let (_, _, _, c2) = p43_calls(r2)
  assert_eq(c2.length(), 1)
  ignore(s.cancel_udf_calculation(1, gen + 1))

  // Host policy is true, but function allowPersistentCache is false -> must strip on save.
  let saved = s.save()
  let reopened = Session::open(saved, @archive.Budget::default())
  defer reopened.close()
  p43_assert_cell(reopened, "B1", Blank)
}
