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
