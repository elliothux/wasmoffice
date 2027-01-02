///|
test "pdf_error_to_core maps structural CoreError variants losslessly" {
  match pdf_error_to_core(VersionMismatch(expected=1UL, actual=2UL)) {
    @base.VersionMismatch(expected=1UL, actual=2UL, reason~) =>
      assert_true(reason.contains("expected 1"))
    _ => fail("expected @base.VersionMismatch")
  }
  match pdf_error_to_core(UnsupportedConstruct(reason="encrypted")) {
    @base.UnsupportedConstruct(reason="encrypted") => ()
    _ => fail("expected @base.UnsupportedConstruct")
  }
  match pdf_error_to_core(UnsupportedFilter(name="JPXDecode")) {
    @base.UnsupportedConstruct(reason~) =>
      assert_true(reason.contains("JPXDecode"))
    _ => fail("expected @base.UnsupportedConstruct for UnsupportedFilter")
  }
  match pdf_error_to_core(ClosedSession(reason="closed")) {
    @base.ClosedSession(reason="closed") => ()
    _ => fail("expected @base.ClosedSession")
  }
  match pdf_error_to_core(InvalidHeader(reason="bad")) {
    @base.CorruptFormat(part="pdf", ..) => ()
    _ => fail("expected @base.CorruptFormat for InvalidHeader")
  }
  match pdf_error_to_core(InvalidSyntax(reason="bad", offset=4)) {
    @base.CorruptFormat(part="pdf", ..) => ()
    _ => fail("expected @base.CorruptFormat for InvalidSyntax")
  }
  match pdf_error_to_core(InvalidXref(reason="bad")) {
    @base.CorruptFormat(part="pdf", ..) => ()
    _ => fail("expected @base.CorruptFormat for InvalidXref")
  }
  match pdf_error_to_core(InvalidObject(obj_num=3, gen_num=0, reason="bad")) {
    @base.CorruptFormat(part="pdf", ..) => ()
    _ => fail("expected @base.CorruptFormat for InvalidObject")
  }
}
