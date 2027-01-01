///|
/// P58.3 Round 6 regression tests covering Codex Round 5 P1-01 DrawingML anchor
/// offset validation, Oracle Invariant 8 offset verification, and O(1) persistent
/// `SheetAxisOpLog` + anchor cache behavior.

///|
fn two_cell_drawing_offsets_xml(
  from_col : Int32,
  from_col_off : Int64,
  from_row : Int32,
  from_row_off : Int64,
  to_col : Int32,
  to_col_off : Int64,
  to_row : Int32,
  to_row_off : Int64,
) -> String {
  "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><xdr:wsDr xmlns:xdr=\"http://schemas.openxmlformats.org/drawingml/2006/spreadsheetDrawing\" xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" xmlns:c=\"http://schemas.openxmlformats.org/drawingml/2006/chart\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><xdr:twoCellAnchor><xdr:from><xdr:col>\{from_col}</xdr:col><xdr:colOff>\{from_col_off}</xdr:colOff><xdr:row>\{from_row}</xdr:row><xdr:rowOff>\{from_row_off}</xdr:rowOff></xdr:from><xdr:to><xdr:col>\{to_col}</xdr:col><xdr:colOff>\{to_col_off}</xdr:colOff><xdr:row>\{to_row}</xdr:row><xdr:rowOff>\{to_row_off}</xdr:rowOff></xdr:to><xdr:graphicFrame><a:graphic><a:graphicData><c:chart r:id=\"rId1\"/></a:graphicData></a:graphic></xdr:graphicFrame></xdr:twoCellAnchor></xdr:wsDr>"
}

///|
fn is_anchor_inverted_reject(f : () -> Unit raise @base.CoreError) -> Bool {
  try {
    f()
    false
  } catch {
    @base.ResourceViolation(reason~, ..) =>
      reason.contains("drawing_anchor_inverted")
    _ => false
  }
}

///|
test "R6-1: inverted or equal vertical anchor endpoints on delete_rows rejected pre-commit" {
  let drawing = two_cell_drawing_offsets_xml(
    5, 111L, 3, 999L, 12, 333L, 17, 444L,
  )
  let zip = make_r5_chart_xlsx(drawing)
  for auto in [false, true] {
    let s = if auto {
      @xlsx.XlsxSession::open_bytes(zip, calc_mode=@formula.CalcMode::Automatic)
    } else {
      @xlsx.XlsxSession::open_bytes(zip)
    }
    let v = s.version_id()
    assert_true(is_anchor_inverted_reject(() => s.delete_rows("Data", 5, 14)))
    assert_true(!s.is_dirty())
    assert_eq(s.version_id(), v)
    s.close()
  }
  let equal_off = two_cell_drawing_offsets_xml(
    5, 111L, 3, 500L, 12, 333L, 4, 500L,
  )
  let s_eq = @xlsx.XlsxSession::open_bytes(make_r5_chart_xlsx(equal_off))
  assert_true(is_anchor_inverted_reject(() => s_eq.delete_rows("Data", 5, 1)))
  assert_true(!s_eq.is_dirty())
  s_eq.close()
  let neg_off = drawing.replace(
    old="<xdr:rowOff>999</xdr:rowOff>",
    new="<xdr:rowOff>-1</xdr:rowOff>",
  )
  let s_neg = @xlsx.XlsxSession::open_bytes(make_r5_chart_xlsx(neg_off))
  let mut neg_rejected = false
  s_neg.insert_rows("Data", 1, 1) catch {
    @base.InvalidTarget(..) => neg_rejected = true
    _ => ()
  }
  assert_true(neg_rejected)
  assert_true(!s_neg.is_dirty())
  s_neg.close()
  let init_inv = two_cell_drawing_offsets_xml(
    5, 111L, 3, 999L, 12, 333L, 3, 100L,
  )
  let s_inv = @xlsx.XlsxSession::open_bytes(make_r5_chart_xlsx(init_inv))
  assert_true(is_policy_reject_err(() => s_inv.insert_rows("Data", 1, 1)))
  assert_true(!s_inv.is_dirty())
  s_inv.close()
}

///|
test "R6-2: inverted horizontal anchor endpoints on delete_cols rejected pre-commit" {
  let drawing = two_cell_drawing_offsets_xml(
    5, 999L, 3, 222L, 12, 333L, 17, 444L,
  )
  let zip = make_r5_chart_xlsx(drawing)
  for auto in [false, true] {
    let s = if auto {
      @xlsx.XlsxSession::open_bytes(zip, calc_mode=@formula.CalcMode::Automatic)
    } else {
      @xlsx.XlsxSession::open_bytes(zip)
    }
    let v = s.version_id()
    assert_true(is_anchor_inverted_reject(() => s.delete_cols("Data", 7, 7)))
    assert_true(!s.is_dirty())
    assert_eq(s.version_id(), v)
    s.close()
  }
}

///|
test "R6-3: valid same-row delete succeeds when to_row_offset > from_row_offset" {
  let drawing = two_cell_drawing_offsets_xml(
    5, 111L, 3, 100L, 12, 333L, 4, 500L,
  )
  let zip = make_r5_chart_xlsx(drawing)
  let s = @xlsx.XlsxSession::open_bytes(
    zip,
    calc_mode=@formula.CalcMode::Automatic,
  )
  s.delete_rows("Data", 5, 1)
  let saved = save_r5(s)
  assert_eq(s.verify_saved_bytes_oracle(saved), [])
  let anchors = open_drawing_anchors(saved, "xl/worksheets/sheet1.xml")
  assert_eq(anchors.length(), 1)
  assert_eq(anchors[0].from_row, Some(3))
  assert_eq(anchors[0].to_row, Some(3))
  assert_eq(anchors[0].from_row_offset, Some(100L))
  assert_eq(anchors[0].to_row_offset, Some(500L))
  s.close()
}

///|
test "R6-4: sequential deletes stop cleanly at inversion boundary and preserve prior edits + undo" {
  let drawing = two_cell_drawing_offsets_xml(
    5, 111L, 3, 114300L, 12, 333L, 17, 57150L,
  )
  let zip = make_r5_chart_xlsx(drawing)
  let s = @xlsx.XlsxSession::open_bytes(
    zip,
    calc_mode=@formula.CalcMode::Automatic,
  )
  for step in 1..<=13 {
    s.delete_rows("Data", 5, 1)
    let saved = save_r5(s)
    assert_eq(s.verify_saved_bytes_oracle(saved), [])
    let anchors = open_drawing_anchors(saved, "xl/worksheets/sheet1.xml")
    assert_eq(anchors[0].from_row, Some(3))
    assert_eq(anchors[0].to_row, Some(17 - step))
    assert_eq(anchors[0].from_row_offset, Some(114300L))
    assert_eq(anchors[0].to_row_offset, Some(57150L))
  }
  let v13 = s.version_id()
  assert_true(is_anchor_inverted_reject(() => s.delete_rows("Data", 5, 1)))
  assert_eq(s.version_id(), v13)
  let saved13 = save_r5(s)
  assert_eq(s.verify_saved_bytes_oracle(saved13), [])
  let a13 = open_drawing_anchors(saved13, "xl/worksheets/sheet1.xml")
  assert_eq(a13[0].from_row, Some(3))
  assert_eq(a13[0].to_row, Some(4))
  assert_true(s.undo())
  let saved12 = save_r5(s)
  assert_eq(s.verify_saved_bytes_oracle(saved12), [])
  let a12 = open_drawing_anchors(saved12, "xl/worksheets/sheet1.xml")
  assert_eq(a12[0].to_row, Some(5))
  s.close()
}

///|
test "R6-5: Oracle Invariant 8 detects rowOff and colOff mutations in saved bytes" {
  let drawing = two_cell_drawing_offsets_xml(
    5, 111L, 3, 222L, 12, 333L, 17, 444L,
  )
  let zip = make_r5_chart_xlsx(drawing)
  let s = @xlsx.XlsxSession::open_bytes(
    zip,
    calc_mode=@formula.CalcMode::Automatic,
  )
  s.insert_rows("Data", 1, 1)
  let saved = save_r5(s)
  assert_eq(s.verify_saved_bytes_oracle(saved), [])
  let tampered_row = replace_zip_entry_text(
    saved, "xl/drawings/drawing1.xml", "<xdr:rowOff>222</xdr:rowOff>", "<xdr:rowOff>119999</xdr:rowOff>",
  )
  assert_true(!s.verify_saved_bytes_oracle(tampered_row).is_empty())
  let tampered_col = replace_zip_entry_text(
    saved, "xl/drawings/drawing1.xml", "<xdr:colOff>111</xdr:colOff>", "<xdr:colOff>88888</xdr:colOff>",
  )
  assert_true(!s.verify_saved_bytes_oracle(tampered_col).is_empty())
  s.close()
}

///|
test "R6-6: compound edit + undo/redo + reopen + O(1) SheetAxisOpLog digest stability" {
  let drawing = two_cell_drawing_offsets_xml(
    5, 111L, 3, 222L, 12, 333L, 17, 444L,
  )
  let zip = make_r5_chart_xlsx(drawing)
  let s = @xlsx.XlsxSession::open_bytes(
    zip,
    calc_mode=@formula.CalcMode::Automatic,
  )
  s.insert_rows("Data", 1, 3)
  s.insert_cols("Data", 1, 2)
  s.delete_rows("Data", 2, 1)
  assert_true(s.undo())
  assert_true(s.undo())
  assert_true(s.redo())
  assert_true(s.redo())
  let saved1 = save_r5(s)
  assert_eq(s.verify_saved_bytes_oracle(saved1), [])
  let a1 = open_drawing_anchors(saved1, "xl/worksheets/sheet1.xml")
  assert_eq(a1[0].from_row, Some(5))
  assert_eq(a1[0].to_row, Some(19))
  assert_eq(a1[0].from_col, Some(7))
  assert_eq(a1[0].to_col, Some(14))
  assert_eq(a1[0].from_row_offset, Some(222L))
  assert_eq(a1[0].from_col_offset, Some(111L))
  assert_eq(a1[0].to_row_offset, Some(444L))
  assert_eq(a1[0].to_col_offset, Some(333L))
  s.close()

  let re = @xlsx.XlsxSession::open_bytes(
    saved1,
    calc_mode=@formula.CalcMode::Automatic,
  )
  re.insert_rows("Data", 1, 1)
  let saved2 = save_r5(re)
  assert_eq(re.verify_saved_bytes_oracle(saved2), [])
  let a2 = open_drawing_anchors(saved2, "xl/worksheets/sheet1.xml")
  assert_eq(a2[0].from_row, Some(6))
  assert_eq(a2[0].to_row, Some(20))
  assert_eq(a2[0].from_col, Some(7))
  assert_eq(a2[0].to_col, Some(14))
  assert_eq(a2[0].from_row_offset, Some(222L))
  assert_eq(a2[0].from_col_offset, Some(111L))
  assert_eq(a2[0].to_row_offset, Some(444L))
  assert_eq(a2[0].to_col_offset, Some(333L))
  re.close()

  // Persistent O(1) SheetAxisOpLog stress and digest determinism.
  let mut log_a = @store.SheetAxisOpLog::empty()
  let mut log_b = @store.SheetAxisOpLog::empty()
  assert_true(log_a.is_empty())
  assert_eq(log_a.length(), 0)
  for i in 1..<=1000 {
    let op = @store.SheetAxisOp::InsertRows(at=i, count=1)
    log_a = log_a.push(op)
    log_b = log_b.push(op)
  }
  assert_eq(log_a.length(), 1000)
  assert_eq(log_a.digest(), log_b.digest())
  assert_eq(log_a.to_array().length(), 1000)
  let diff = log_a.push(@store.SheetAxisOp::DeleteRows(at=5, count=1))
  assert_eq(log_a.length(), 1000)
  assert_eq(diff.length(), 1001)
  assert_true(diff.digest() != log_a.digest())
}
