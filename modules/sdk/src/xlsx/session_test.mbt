///|
test "sdk xlsx session creates, edits, saves and reopens" {
  let book = @xlsx.XlsxSession::create()
  defer book.close()
  let query = book.query()
  guard query is { "sheets": Array([{ "id": String(sheet), .. }, ..]), .. } else {
    fail("Expected initial worksheet")
  }
  ignore(book.replace_cell(sheet, "A1", "42"))
  let saved = book.save()
  let reopened = @xlsx.XlsxSession::open(saved)
  defer reopened.close()
  let check = reopened.query(sheet~, range="A1")
  assert_true(check.stringify().contains("42"))
}

///|
test "sdk xlsx high-level get_cell, set_cell, set_formula and A1 validation" {
  let book = @xlsx.XlsxSession::create()
  defer book.close()
  let sheet_list = book.sheets()
  guard sheet_list is Array([{ "name": String(sheet_name), .. }, ..]) else {
    fail("Expected worksheet name")
  }
  let written = book.set_cell(sheet_name, "b2", "=1+1", literal=true)
  assert_true(written.stringify().contains("\"kind\":\"text\""))
  let got = book.get_cell(sheet_name, "B2")
  assert_true(got.stringify().contains("=1+1"))
  ignore(book.set_formula(sheet_name, "C1", "SUM(1,2)"))
  ignore(book.recalculate())
  let calc = book.get_cell(sheet_name, "C1")
  assert_true(calc.stringify().contains("\"display\":\"3\""))
  let mut bad_addr = false
  ignore(book.get_cell(sheet_name, "NOT_A_CELL")) catch {
    @failure.Failure(code~, ..) => {
      assert_eq(code, "invalid-operation")
      bad_addr = true
    }
  }
  assert_true(bad_addr)
  let mut empty_formula = false
  ignore(book.set_formula(sheet_name, "C2", " = ")) catch {
    @failure.Failure(code~, ..) => {
      assert_eq(code, "invalid-operation")
      empty_formula = true
    }
  }
  assert_true(empty_formula)
  let rev_before = book.revision()
  let mut missing_font = false
  ignore(book.export_pdf(sheet=sheet_name)) catch {
    @failure.Failure(code~, ..) => {
      assert_eq(code, "missing-font")
      missing_font = true
    }
  }
  assert_true(missing_font)
  assert_eq(book.revision(), rev_before)
}
