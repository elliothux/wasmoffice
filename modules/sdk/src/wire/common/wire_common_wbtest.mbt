///|
test "OutputStore clears slots when live count reaches zero across 200 cycles" {
  let store = OutputStore::new()
  for i in 0..<200 {
    let slot = store.push(b"payload")
    assert_eq(slot, 0)
    assert_eq(store.live_len(), 1)
    assert_eq(store.take(slot), b"payload")
    assert_eq(store.live_len(), 0)
    assert_eq(store.slot_count(), 0)
    ignore(i)
  }
  let s0 = store.push(b"hello")
  let s1 = store.push(b"world")
  assert_eq(s0, 0)
  assert_eq(s1, 1)
  assert_eq(store.take_opt(s0), Some(b"hello"))
  assert_eq(store.live_len(), 1)
  assert_eq(store.take_opt(s0), None)
  assert_eq(store.take_opt(-1), None)
  assert_eq(store.take_latest(), Some(b"world"))
  assert_eq(store.slot_count(), 0)
  assert_eq(store.take_latest(), None)
  ignore(store.push(b"empty"))
  store.clear()
  assert_eq(store.slot_count(), 0)
  assert_eq(store.take_latest(), None)
}

///|
test "CancelRegistry create trigger resolve free and handle collision guard" {
  let reg = CancelRegistry::new()
  let zero = reg.resolve(0)
  assert_true(zero is Ok(_))
  let id1 = reg.create()
  assert_eq(id1, 1)
  let id2 = reg.create()
  assert_eq(id2, 2)
  assert_eq(reg.trigger(id1, "user abort"), 1)
  match reg.resolve(id1) {
    Ok(tok) => {
      assert_true(tok.is_cancelled())
      assert_eq(tok.reason(), Some("user abort"))
    }
    Err(msg) => fail(msg)
  }
  assert_eq(reg.free(id1), 1)
  assert_eq(reg.free(id1), 0)
  assert_true(reg.resolve(id1) is Err(_))

  let map : Map[Int32, Int32] = Map([])
  map[1] = 10
  map[2] = 20
  let next_id : Ref[Int32] = { val: 2147483647, }
  assert_eq(alloc_handle(map, next_id), 3)
  assert_eq(next_id.val, 4)
}

///|
test "wire parsers and pure structural error code mapping" {
  assert_eq(
    parse_decimal_uint64("18446744073709551615"),
    Ok(0xFFFF_FFFF_FFFF_FFFFUL),
  )
  assert_true(parse_decimal_uint64("18446744073709551616") is Err(_))
  assert_true(parse_decimal_uint64("-1") is Err(_))
  assert_eq(
    core_error_code(
      @base.PermissionDenied(
        permission=@base.Permission::EditContent,
        detail="no",
      ),
    ),
    PermissionDenied,
  )
  assert_eq(core_error_code(@base.Cancelled(reason="stop")), Cancelled)
  assert_eq(
    core_error_code(
      @base.VersionMismatch(expected=1UL, actual=2UL, reason="drift"),
    ),
    VersionMismatch,
  )
  assert_eq(
    core_error_code(@base.ReplayMismatch(reason="source version drift")),
    StaleSnapshot,
  )
  assert_eq(
    core_error_code(@base.ClosedSession(reason="closed")),
    ClosedSession,
  )
  assert_eq(
    core_error_code(@base.InvalidTarget(reason="DOCX session is closed")),
    InvalidTarget,
  )
  assert_eq(
    core_error_code(@base.CorruptFormat(part="zip", reason="bad crc")),
    Corruption,
  )
  assert_eq(
    core_error_code(@base.UnsupportedConstruct(reason="protected L3 span")),
    UnsupportedConstruct,
  )
  assert_eq(
    core_error_code(@base.BudgetExceeded(kind="ops", actual=2, limit=1)),
    ResourceLimit,
  )
  assert_eq(
    core_error_code(
      @base.ResourceViolation(reason="protected word in reason", resource=None),
    ),
    ResourceLimit,
  )
  assert_eq(core_error_code(@base.IoError(reason="boom")), IoError)
}

///|
fn parse_obj(raw : String) -> Map[String, Json] {
  let parsed = @json.parse(raw) catch { e => abort("bad test json: \{e}") }
  guard parsed is Object(obj) else { abort("expected json object") }
  obj
}

///|
test "P1-05: effective_budget inherits base limits and tightens per-field without loosening" {
  let max_i32 = 2147483647
  let base_zero = @base.Budget::new(
    max_ops=0,
    max_nodes=max_i32,
    max_bytes=max_i32,
    max_resources=max_i32,
  )
  let base_ten = @base.Budget::new(
    max_ops=10,
    max_nodes=100,
    max_bytes=5000,
    max_resources=20,
  )

  // Omitted / null inherits base as-is (None or Some).
  assert_eq(effective_budget(None, parse_obj("{}")), Ok(None))
  assert_eq(effective_budget(None, parse_obj("{\"budget\":null}")), Ok(None))
  assert_eq(
    effective_budget(Some(base_zero), parse_obj("{}")),
    Ok(Some(base_zero)),
  )
  assert_eq(
    effective_budget(Some(base_zero), parse_obj("{\"budget\":null}")),
    Ok(Some(base_zero)),
  )

  // Empty budget object {} MUST preserve base max_ops=0 instead of resetting to INT32_MAX!
  assert_eq(
    effective_budget(Some(base_zero), parse_obj("{\"budget\":{}}")),
    Ok(Some(base_zero)),
  )

  // Partial override { maxBytes: 10000 } inherits base max_ops=0 and tightens max_bytes.
  let expected_partial = @base.Budget::new(
    max_ops=0,
    max_nodes=max_i32,
    max_bytes=10000,
    max_resources=max_i32,
  )
  assert_eq(
    effective_budget(
      Some(base_zero),
      parse_obj("{\"budget\":{\"maxBytes\":10000}}"),
    ),
    Ok(Some(expected_partial)),
  )

  // Per-field min: tightens maxOps (10->0) and maxNodes (100->4), refuses to loosen maxBytes (5000 vs 99999) or maxResources (20 vs 50).
  let expected_min = @base.Budget::new(
    max_ops=0,
    max_nodes=4,
    max_bytes=5000,
    max_resources=20,
  )
  assert_eq(
    effective_budget(
      Some(base_ten),
      parse_obj(
        "{\"budget\":{\"maxOps\":0,\"maxNodes\":4,\"maxBytes\":99999,\"maxResources\":50}}",
      ),
    ),
    Ok(Some(expected_min)),
  )

  // Base None + op budget applies op budget directly.
  let expected_op_only = @base.Budget::new(
    max_ops=max_i32,
    max_nodes=max_i32,
    max_bytes=10000,
    max_resources=max_i32,
  )
  assert_eq(
    effective_budget(None, parse_obj("{\"budget\":{\"maxBytes\":10000}}")),
    Ok(Some(expected_op_only)),
  )

  // Validation errors still surface cleanly.
  assert_true(
    effective_budget(Some(base_ten), parse_obj("{\"budget\":{\"maxOps\":-1}}"))
    is Err(_),
  )
  assert_true(
    effective_budget(Some(base_ten), parse_obj("{\"budget\":\"bad\"}"))
    is Err(_),
  )
}
