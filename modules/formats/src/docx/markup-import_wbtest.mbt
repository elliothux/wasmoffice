///|
let markup_test_png_b64 : String = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="

///|
fn markup_expect_error(
  f : () -> Unit raise @failure.Failure,
  expected_code : String,
) -> Unit raise {
  try f() catch {
    @failure.Failure(code~, ..) => assert_eq(code, expected_code)
  } noraise {
    _ => fail("expected failure code: " + expected_code)
  }
}

///|
fn markup_all_text(session : Session) -> String raise @failure.Failure {
  let tree = WordTree::new(session.document())
  let paras : Array[String] = []
  let mut current_para : Int32? = None
  let buf = StringBuilder()
  for node in docx_texts(tree) {
    if current_para is Some(prev) && prev != node.paragraph {
      paras.push(buf.to_string())
      buf.reset()
    }
    current_para = Some(node.paragraph)
    buf.write_string(inline_text(tree.nodes[node.id]))
  }
  if current_para is Some(_) {
    paras.push(buf.to_string())
  }
  paras.join("\n")
}

///|
fn markup_rels_xml(session : Session) -> String raise @failure.Failure {
  let saved = session.save()
  let pkg = @opc.Package::open(saved, @archive.Budget::default())
  defer pkg.close()
  let rels_name = "word/_rels/document.xml.rels"
  if pkg.names.contains(rels_name.to_lower()) {
    pkg.xml(rels_name).source()
  } else {
    ""
  }
}

///|
fn markup_has_diag(
  diags : Array[MarkupImportDiagnostic],
  code : String,
) -> Bool {
  diags.iter().any(d => d.code == code)
}

///|
fn markup_assert_clean_baseline(session : Session) -> Unit raise {
  assert_eq(session.revision, 0)
  assert_eq(session.content_revision, 0)
  assert_true(session.history.is_empty())
  assert_true(session.redo.is_empty())
  assert_eq(session.history_bytes, 0)
}

///|
test "import_markup markdown supports CJK+EN, GFM table, lists, links, PNG, BOM, baseline reset, and round-trip" {
  let md = "\u{feff}# 标题 Heading\n\n" +
    "Hello **bold** *italic* ~~strike~~ `code` 🚀 世界。\n\n" +
    "> 引用 quote\n\n" +
    "- item 1\n  1. nested 1\n- [x] done\n- [ ] todo\n\n" +
    "| 左 Left | 中 Center | 右 Right |\n" +
    "|:--------|:---------:|---------:|\n" +
    "| A1      | B1        | C1       |\n" +
    "| 你好    | 2         | 3        |\n\n" +
    "Safe [site](https://example.com \"Title\") and <hello@example.com>.\n\n" +
    "![dot](data:image/png;base64,\{markup_test_png_b64})\n\n" +
    "---\n"
  let budget = @archive.Budget::default()
  let (session, diags) = Session::import_markup(
    @utf8.encode(md),
    "markdown",
    budget,
  )
  defer session.close()
  markup_assert_clean_baseline(session)
  let _ = diags
  let text = markup_all_text(session)
  assert_true(text.contains("标题 Heading"))
  assert_true(text.contains("bold"))
  assert_true(text.contains("strike"))
  assert_true(text.contains("🚀 世界"))
  assert_true(text.contains("引用 quote"))
  assert_true(text.contains("☑ done"))
  assert_true(text.contains("☐ todo"))
  assert_true(text.contains("左 Left"))
  assert_true(text.contains("你好"))
  assert_true(text.contains("site"))
  assert_true(
    session
    .relationships()
    .iter()
    .any(r => r.external && r.target == "https://example.com"),
  )
  assert_true(
    session
    .relationships()
    .iter()
    .any(r => r.external && r.target == "mailto:hello@example.com"),
  )
  assert_true(
    session
    .relationships()
    .iter()
    .any(r => !r.external && r.kind.has_suffix("/image")),
  )
  let tree = WordTree::new(session.document())
  assert_true(tree.order.any(id => tree.nodes[id].name == "tbl"))
  assert_true(tree.order.any(id => tree.nodes[id].name == "strike"))
  // First edit then undo must revert to imported baseline without deleting imported content
  let first_text_node = session.texts[0].id
  let original_first = inline_text(tree.nodes[first_text_node])
  assert_eq(session.replace(first_text_node, 0, "MODIFIED"), 1)
  assert_true(markup_all_text(session).contains("MODIFIED"))
  ignore(session.undo_edit(1))
  assert_true(markup_all_text(session).contains(original_first))
  assert_true(session.history.is_empty())
  // Save and reopen round-trip
  let saved = session.save()
  let reopened = Session::open(saved, budget)
  defer reopened.close()
  let rtext = markup_all_text(reopened)
  assert_true(rtext.contains("标题 Heading"))
  assert_true(rtext.contains("你好"))
  assert_true(
    reopened
    .relationships()
    .iter()
    .any(r => r.external && r.target == "https://example.com"),
  )
}

///|
test "import_markup markdown strips raw HTML, unsafe links, and external or local images" {
  let md = "# 安全检查\n\n" +
    "Inline <script>alert(1)</script> text.\n\n" +
    "<div>block html</div>\n\n" +
    "[js](javascript:alert(1)) [vbs](vbscript:msgbox(1)) [local](file:///etc/passwd) [anchor](#top) [data](data:text/html,hi)\n\n" +
    "![ext](https://evil.example/a.png) ![rel](./local.png) ![svg](data:image/svg+xml;base64,PHN2Zy8+)\n"
  let (session, diags) = Session::import_markup(
    @utf8.encode(md),
    "markdown",
    @archive.Budget::default(),
  )
  defer session.close()
  assert_true(markup_has_diag(diags, "active-content-stripped"))
  assert_true(markup_has_diag(diags, "html-dropped"))
  assert_true(markup_has_diag(diags, "unsafe-link-stripped"))
  assert_true(markup_has_diag(diags, "external-resource-blocked"))
  assert_true(markup_has_diag(diags, "local-link-unwrapped"))
  let text = markup_all_text(session)
  assert_true(text.contains("js"))
  assert_true(text.contains("vbs"))
  assert_true(text.contains("local"))
  assert_true(text.contains("anchor"))
  assert_true(text.contains("ext"))
  assert_true(!text.contains("alert(1)"))
  let rels_xml = markup_rels_xml(session).to_lower()
  assert_true(!rels_xml.contains("javascript:"))
  assert_true(!rels_xml.contains("vbscript:"))
  assert_true(!rels_xml.contains("file://"))
  assert_true(!rels_xml.contains("evil.example"))
  assert_true(!rels_xml.contains("data:text/html"))
}

///|
test "import_markup html handles CJK+EN, tables, structural unwrap, PNG, sanitization, and round-trip" {
  let html = "\u{feff}<!doctype html><html><head><title>Ignored</title><script>evil()</script><style>body{color:red}</style></head><body>" +
    "<section><article><h1 style=\"font-size: 1.2em; color: rgba(0,0,0,0.5)\">中文标题</h1>" +
    "<p onclick=\"alert(1)\" onmouseover=\"x()\">Hello <strong>bold</strong> <em>em</em> <u>u</u> <s>s</s> <mark>marked</mark></p>" +
    "<p><a href=\"https://example.com\">SafeLink</a> <a href=\"javascript:alert(2)\">BadJS</a> <a href=\"file:///secret\">BadFile</a></p>" +
    "<p><img src=\"https://evil.example/tracker.png\" alt=\"TrackerAlt\"><img src=\"http://evil.example/t.png\"><img src=\"data:image/png;base64,\{markup_test_png_b64}\" alt=\"OkPng\"></p>" +
    "<iframe src=\"https://evil.example\"></iframe><object></object><embed><svg onload=\"x()\"></svg><math></math>" +
    "<ul><li>列表一</li><li>Item 2</li></ul>" +
    "<table border=\"1\"><thead><tr><th colspan=\"2\">Header</th></tr></thead><tbody><tr><td rowspan=\"2\">Span</td><td>V1</td></tr><tr><td>V2</td></tr></tbody></table>" +
    "<hr></article></section></body></html>"
  let budget = @archive.Budget::default()
  let (session, diags) = Session::import_markup(
    @utf8.encode(html),
    "html",
    budget,
  )
  defer session.close()
  markup_assert_clean_baseline(session)
  assert_true(markup_has_diag(diags, "active-content-stripped"))
  assert_true(markup_has_diag(diags, "unsafe-link-stripped"))
  assert_true(markup_has_diag(diags, "external-resource-blocked"))
  assert_true(markup_has_diag(diags, "element-unwrapped"))
  assert_true(markup_has_diag(diags, "style-downgraded"))
  let text = markup_all_text(session)
  assert_true(text.contains("中文标题"))
  assert_true(text.contains("marked"))
  assert_true(text.contains("BadJS"))
  assert_true(text.contains("BadFile"))
  assert_true(text.contains("TrackerAlt"))
  assert_true(text.contains("列表一"))
  assert_true(text.contains("Header"))
  assert_true(text.contains("Span"))
  assert_true(!text.contains("evil()"))
  assert_true(!text.contains("Ignored"))
  let rels_xml = markup_rels_xml(session).to_lower()
  assert_true(rels_xml.contains("https://example.com"))
  assert_true(!rels_xml.contains("javascript:"))
  assert_true(!rels_xml.contains("file://"))
  assert_true(!rels_xml.contains("evil.example"))
  assert_true(
    session
    .relationships()
    .iter()
    .any(r => !r.external && r.kind.has_suffix("/image")),
  )
  let saved = session.save()
  let reopened = Session::open(saved, budget)
  defer reopened.close()
  assert_true(markup_all_text(reopened).contains("中文标题"))
  assert_true(
    WordTree::new(reopened.document()).order.any(id => {
      WordTree::new(reopened.document()).nodes[id].name == "tbl"
    }),
  )
}

///|
test "import_markup rejects invalid kind, invalid UTF-8, binary masquerading, empty content, and over-budget limits" {
  let budget = @archive.Budget::default()
  markup_expect_error(
    () => ignore(Session::import_markup(b"# hi", "rst", budget)),
    "invalid-operation",
  )
  for
    bad in [
      b"\xc0\xaf", b"\xe4\xb8", b"\xed\xa0\x80", b"\xf4\x90\x80\x80", b"\x80x",
    ] {
    markup_expect_error(
      () => ignore(Session::import_markup(bad, "markdown", budget)),
      "invalid-utf8",
    )
  }
  for
    bin in [
      b"%PDF-1.7\n", b"PK\x03\x04foo", b"\xd0\xcf\x11\xe0foo", b"\x89PNG\r\n\x1a\n",
      b"hi\x00there",
    ] {
    markup_expect_error(
      () => ignore(Session::import_markup(bin, "html", budget)),
      "unsupported-input",
    )
  }
  for
    empty in [
      b"", b"   \n\t ", b"<script>alert(1)</script>", b"<img src=\"https://evil.example/a.png\">",
    ] {
    markup_expect_error(
      () => ignore(Session::import_markup(empty, "html", budget)),
      "unsupported-input",
    )
  }
  let base = MarkupImportLimits::default()
  markup_expect_error(
    () => {
      ignore(
        Session::import_markup(@utf8.encode("123456"), "markdown", budget, limits={
          ..base,
          maxBytes: 4,
        }),
      )
    },
    "limit-exceeded",
  )
  markup_expect_error(
    () => {
      ignore(
        Session::import_markup(
          @utf8.encode("你好世界"),
          "markdown",
          budget,
          limits={ ..base, maxChars: 2, },
        ),
      )
    },
    "limit-exceeded",
  )
  markup_expect_error(
    () => {
      ignore(
        Session::import_markup(
          @utf8.encode("<div><div><div><p>x</p></div></div></div>"),
          "html",
          budget,
          limits={ ..base, maxDepth: 2, },
        ),
      )
    },
    "limit-exceeded",
  )
  markup_expect_error(
    () => {
      ignore(
        Session::import_markup(
          @utf8.encode("<p>a</p><p>b</p><p>c</p>"),
          "html",
          budget,
          limits={ ..base, maxParagraphs: 2, },
        ),
      )
    },
    "limit-exceeded",
  )
  markup_expect_error(
    () => {
      ignore(
        Session::import_markup(
          @utf8.encode("<p>a</p><p>b</p>"),
          "html",
          budget,
          limits={ ..base, maxNodes: 2, },
        ),
      )
    },
    "limit-exceeded",
  )
  let png_md = @utf8.encode(
    "![a](data:image/png;base64,\{markup_test_png_b64}) ![b](data:image/png;base64,\{markup_test_png_b64})",
  )
  markup_expect_error(
    () => {
      ignore(
        Session::import_markup(png_md, "markdown", budget, limits={
          ..base,
          maxImages: 1,
        }),
      )
    },
    "limit-exceeded",
  )
  markup_expect_error(
    () => {
      ignore(
        Session::import_markup(png_md, "markdown", budget, limits={
          ..base,
          maxImageBytes: 10,
        }),
      )
    },
    "limit-exceeded",
  )
}

///|
test "import_markup html enforces 63-column limit and preserves visible caption" {
  let budget = @archive.Budget::default()
  let row63 = Array::makei(63, i => "<td>c\{i}</td>").join("")
  let html63 = @utf8.encode(
    "<table><caption>Quarterly Totals</caption><tr>\{row63}</tr></table>",
  )
  let (session63, _) = Session::import_markup(html63, "html", budget)
  defer session63.close()
  let xml63 = session63.document().source()
  let cap_pos = xml63.find("Quarterly Totals").unwrap_or(-1)
  let tbl_pos = match xml63.find("<w:tbl") {
    Some(i) => i
    None => xml63.find("<od:tbl").unwrap_or(-1)
  }
  assert_true(cap_pos >= 0 && tbl_pos > cap_pos)
  assert_true(xml63.contains("c62"))

  let row64 = Array::makei(64, i => "<td>c\{i}</td>").join("")
  let html64 = @utf8.encode("<table><tr>\{row64}</tr></table>")
  markup_expect_error(
    () => ignore(Session::import_markup(html64, "html", budget)),
    "limit-exceeded",
  )

  let html_span64 = @utf8.encode(
    "<table><tr><td>a</td><td colspan=\"63\">overflow</td></tr></table>",
  )
  markup_expect_error(
    () => ignore(Session::import_markup(html_span64, "html", budget)),
    "limit-exceeded",
  )
}
