///|
test "protocol scalars reject fractional, negative, NaN and out-of-range values" {
  let ok_int : @common.RequestInt = @common.request(Json(42))
  assert_eq(ok_int.value, 42)
  let ok_i64 : @common.RequestInt64 = @common.request(Json(9007199254740991.0))
  assert_eq(ok_i64.value, 9007199254740991L)
  let ok_num : @common.RequestNumber = @common.request(Json(12.5))
  assert_eq(ok_num.value, 12.5)
  let ok_null : @common.RequiredNullable[@common.RequestInt] = @common.request(
    Json::null(),
  )
  assert_true(ok_null.value is None)
  let ok_some : @common.RequiredNullable[@common.RequestInt] = @common.request(
    Json(7),
  )
  assert_eq(ok_some.value.map(v => v.value), Some(7))
  let ok_off : @common.DecimalOffset64 = @common.request(
    Json("18446744073709551615"),
  )
  assert_eq(ok_off.value, "18446744073709551615")

  for bad in [Json(-1), Json(1.5), Json("1"), Json::null()] {
    let mut rejected = false
    try {
      let _ : @common.RequestInt = @common.request(bad)
    } catch {
      @failure.Failure(code~, ..) => {
        assert_eq(code, "invalid-operation")
        rejected = true
      }
    }
    assert_true(rejected)
  }
  for bad in [Json("NaN"), Json("Infinity"), Json::null()] {
    let mut rejected = false
    try {
      let _ : @common.RequestNumber = @common.request(bad)
    } catch {
      @failure.Failure(code~, ..) => {
        assert_eq(code, "invalid-operation")
        rejected = true
      }
    }
    assert_true(rejected)
  }
  for
    bad in [
      Json("18446744073709551616"),
      Json(""),
      Json("-1"),
      Json("123a"),
      Json(42),
    ] {
    let mut rejected = false
    try {
      let _ : @common.DecimalOffset64 = @common.request(bad)
    } catch {
      @failure.Failure(code~, ..) => {
        assert_eq(code, "invalid-operation")
        rejected = true
      }
    }
    assert_true(rejected)
  }
}
