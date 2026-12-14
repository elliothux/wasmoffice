///|
test "PDF converted table numbers preserve scale, sign, and text identifiers" {
  assert_eq(table_number("−7.5%"), Some(("-0.075", "0.0%")))
  assert_eq(table_number("1,234.50"), Some(("1234.50", "#,##0.00")))
  assert_eq(table_number("($42.50)"), Some(("-42.50", "\"$\"0.00;(\"$\"0.00)")))
  for text in ["0009", ",123", "23,45", "12.345,678", "=1+1", "+-14", "¥15%"] {
    assert_true(table_number(text) is None)
  }
}
