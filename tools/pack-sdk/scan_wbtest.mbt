///|
test "extract_module_specifiers handles surrogate pairs, CR/LS comments, template interpolations, and escapes" {
  let s1 =
    #|const emoji = "\uD83D\uDE00";
    #|import "undeclared-after-pair";
  assert_eq(extract_module_specifiers(s1), ["undeclared-after-pair"])

  let s2 = "// comment\rimport \"undeclared-after-cr\";\u{2028}import \"after-ls\";"
  assert_eq(extract_module_specifiers(s2), ["undeclared-after-cr", "after-ls"])

  let s3 = "export const label = `${(await import(\"undeclared-tpl\")).name}`;"
  assert_eq(extract_module_specifiers(s3), ["undeclared-tpl"])

  let s4 = "import \"\\u0072eact\";\nimport \"\\u{78}yz\";"
  assert_eq(extract_module_specifiers(s4), ["react", "xyz"])

  let s5 = "const lone = \"\\uD800\";\nimport \"after-lone\";"
  assert_eq(extract_module_specifiers(s5), ["after-lone"])

  let s6 = "const ok = !/[\"\\\\]/u.test(v);\nimport \"after-regex\";"
  assert_eq(extract_module_specifiers(s6), ["after-regex"])

  let s7 = "const r1 = count++ / (await import(\"missing-inc\")).scale / 2;"
  assert_eq(extract_module_specifiers(s7), ["missing-inc"])

  let s8 = "const r2 = count-- / (await import(\"missing-dec\")).scale / 2;"
  assert_eq(extract_module_specifiers(s8), ["missing-dec"])

  let s9 = "const r3 = counts.in++ / (await import(\"missing-prop-inc\")).scale / 2;"
  assert_eq(extract_module_specifiers(s9), ["missing-prop-inc"])

  let s10 = "const r4 = counts.in-- / (await import(\"missing-prop-dec\")).scale / 2;"
  assert_eq(extract_module_specifiers(s10), ["missing-prop-dec"])

  let s11 = "const options = { ...import(\"missing-spread\") };"
  assert_eq(extract_module_specifiers(s11), ["missing-spread"])
}

///|
test "extract_module_specifiers fails closed on malformed string or lone surrogate specifier" {
  let bad_spec = "import \"\\uD800\";"
  assert_true(
    try {
      let _ = extract_module_specifiers(bad_spec)
      false
    } catch {
      _ => true
    },
  )
  let unclosed = "const x = \"unterminated;"
  assert_true(
    try {
      let _ = extract_module_specifiers(unclosed)
      false
    } catch {
      _ => true
    },
  )
  let raw_newline = "const x = \"line1\nline2\";"
  assert_true(
    try {
      let _ = extract_module_specifiers(raw_newline)
      false
    } catch {
      _ => true
    },
  )
  let unclosed_comment = "/* unterminated"
  assert_true(
    try {
      let _ = extract_module_specifiers(unclosed_comment)
      false
    } catch {
      _ => true
    },
  )
}
