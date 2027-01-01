///|
/// White-box tests for local embedded URI validation in `wasmoffice/sdk/embedded/pptx`.

///|
test "validate_local_embedded_uri rejects external schemes, traversal, and encoded separators" {
  let bad_uris = [
    "", "http://evil.invalid/book.xlsx", "HTTPS://evil.invalid/book.xlsx", "file:///etc/passwd",
    "ftp://example.com/a.xlsx", "data:application/octet-stream;base64,AA==", "../embeddings/book.xlsx",
    "ppt/embeddings/../secret.xlsx", "/ppt/embeddings/book.xlsx", "ppt\\embeddings\\book.xlsx",
    "ppt/embeddings/%2e%2e/secret.xlsx", "ppt/embeddings/a%2Fb.xlsx", "ppt/embeddings/a%5Cb.xlsx",
  ]
  for uri in bad_uris {
    let err = try {
      validate_local_embedded_uri(uri, label="embedded workbook part")
      None
    } catch {
      e => Some(e)
    }
    inspect(err is Some(@base.PermissionDenied(..)), content="true")
  }
  // Valid local OPC part paths pass cleanly.
  validate_local_embedded_uri(
    "ppt/embeddings/wb1.xlsx",
    label="embedded workbook part",
  )
  validate_local_embedded_uri("ppt/charts/chart1.xml", label="chart part")
}

///|
test "is_external_formula_ref separates local table refs from external workbooks and UNC paths" {
  assert_false(is_external_formula_ref("Table1[Revenue]"))
  assert_false(is_external_formula_ref("Sheet1!Table1[[#Data],[Revenue]]"))
  assert_false(is_external_formula_ref("'Q1:Q2'!$B$2:$B$3"))
  assert_true(is_external_formula_ref("[other.xlsx]Sheet1!$B$2:$B$3"))
  assert_true(is_external_formula_ref("'[path/other.xlsx]Sheet 1'!$B$2"))
  assert_true(is_external_formula_ref("(Table1[Revenue],[other.xlsx]S!$A$1)"))
  assert_true(is_external_formula_ref("\\\\server\\share\\book.xlsx"))
  assert_true(is_external_formula_ref("https://evil.invalid/book.xlsx"))
}
