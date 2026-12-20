///|
test "recovery checks require the next sequence and actual document revision" {
  let cursor = @common.RecoveryCursor::new()
  let start = cursor.step("recoveryPoint", {}, 4)
  json_inspect(start, content={ "sequence": 0, "revision": 4 })
  let step : Json = { "sequence": 1, "revision": 4 }
  json_inspect(cursor.step("recoveryCheck", step, 4), content={
    "sequence": 0,
    "revision": 4,
  })
  let committed : Json = { "sequence": 1, "revision": 5 }
  json_inspect(cursor.step("recoveryAdvance", committed, 5), content={
    "sequence": 1,
    "revision": 5,
  })
  try cursor.step("recoveryCheck", committed, 5) catch {
    @failure.Failure(code="stale-revision", ..) => ()
    error => raise error
  } noraise {
    _ => fail("Duplicate sequence was accepted")
  }
  let stale : Json = { "sequence": 2, "revision": 4 }
  try cursor.step("recoveryCheck", stale, 5) catch {
    @failure.Failure(code="stale-revision", ..) => ()
    error => raise error
  } noraise {
    _ => fail("Stale document revision was accepted")
  }
  json_inspect(cursor.step("recoveryPoint", {}, 5), content={
    "sequence": 1,
    "revision": 5,
  })
}
