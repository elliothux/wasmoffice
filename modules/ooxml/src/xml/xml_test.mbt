///|
fn encode_utf16(text : String, little_endian : Bool, bom : Bool) -> Bytes {
  let out : Array[Byte] = []
  if bom {
    if little_endian {
      out.push(0xff)
      out.push(0xfe)
    } else {
      out.push(0xfe)
      out.push(0xff)
    }
  }
  for i in 0..<text.length() {
    let cu = text[i].to_int()
    if little_endian {
      out.push((cu & 0xff).to_byte())
      out.push(((cu >> 8) & 0xff).to_byte())
    } else {
      out.push(((cu >> 8) & 0xff).to_byte())
      out.push((cu & 0xff).to_byte())
    }
  }
  Bytes::from_array(out)
}

///|
test "decodes UTF-8, UTF-8 BOM, UTF-16LE, UTF-16BE, ISO-8859-1, and Windows-1252" {
  // UTF-8 plain with CJK + supplementary emoji (surrogate pair in UTF-16).
  let u8 = @xml.XmlDocument::parse_bytes(
    b"<?xml version=\"1.0\" encoding=\"UTF-8\"?><r>\xe4\xb8\xad\xf0\x9f\x98\x80</r>",
  )
  assert_eq(u8.encoding(), @xml.XmlEncoding::Utf8)
  assert_eq(u8.root().text, "中😀")
  // UTF-8 with BOM.
  let u8_bom = @xml.XmlDocument::parse_bytes(b"\xef\xbb\xbf<r>bom</r>")
  assert_eq(u8_bom.encoding(), @xml.XmlEncoding::Utf8Bom)
  assert_eq(u8_bom.root().text, "bom")
  // UTF-16LE with BOM and without BOM.
  let le_src = "<?xml version=\"1.0\" encoding=\"UTF-16\"?><r>héllo 😀</r>"
  let le_bom = @xml.XmlDocument::parse_bytes(encode_utf16(le_src, true, true))
  assert_eq(le_bom.encoding(), @xml.XmlEncoding::Utf16Le)
  assert_eq(le_bom.root().text, "héllo 😀")
  let le_nobom = @xml.XmlDocument::parse_bytes(
    encode_utf16(le_src, true, false),
  )
  assert_eq(le_nobom.encoding(), @xml.XmlEncoding::Utf16Le)
  assert_eq(le_nobom.root().text, "héllo 😀")
  // UTF-16BE with BOM and without BOM.
  let be_bom = @xml.XmlDocument::parse_bytes(encode_utf16(le_src, false, true))
  assert_eq(be_bom.encoding(), @xml.XmlEncoding::Utf16Be)
  assert_eq(be_bom.root().text, "héllo 😀")
  let be_nobom = @xml.XmlDocument::parse_bytes(
    encode_utf16(le_src, false, false),
  )
  assert_eq(be_nobom.encoding(), @xml.XmlEncoding::Utf16Be)
  assert_eq(be_nobom.root().text, "héllo 😀")
  // ISO-8859-1 (café with 0xE9 byte).
  let latin_bytes = b"<?xml version=\"1.0\" encoding=\"ISO-8859-1\"?><r>caf\xe9</r>"
  let latin = @xml.XmlDocument::parse_bytes(latin_bytes)
  assert_eq(latin.encoding(), @xml.XmlEncoding::Iso88591)
  assert_eq(latin.root().text, "café")
  // Windows-1252 (0x80 = Euro sign, 0x97 = em-dash).
  let cp_bytes = b"<?xml version=\"1.0\" encoding=\"windows-1252\"?><r>\x8010\x97ok</r>"
  let cp = @xml.XmlDocument::parse_bytes(cp_bytes)
  assert_eq(cp.encoding(), @xml.XmlEncoding::Windows1252)
  assert_eq(cp.root().text, "€10—ok")
}

///|
test "rejects invalid encodings, lone surrogates, and declaration conflicts" {
  // Invalid UTF-8.
  try {
    ignore(@xml.XmlDocument::parse_bytes(b"<r>\xff\xfe</r>"))
    fail("expected invalid UTF-8 failure")
  } catch {
    @base.CorruptFormat(..) => ()
    err => fail("unexpected error: \{Repr(err)}")
  }
  // Odd-length UTF-16LE.
  try {
    ignore(@xml.XmlDocument::parse_bytes(b"\xff\xfe\x3c\x00\x72"))
    fail("expected truncated UTF-16LE")
  } catch {
    @base.CorruptFormat(..) => ()
    err => fail("unexpected error: \{Repr(err)}")
  }
  // Lone high surrogate in UTF-16LE.
  let lone = b"\xff\xfe\x3c\x00\x72\x00\x3e\x00\x00\xd8\x3c\x00\x2f\x00\x72\x00\x3e\x00"
  try {
    ignore(@xml.XmlDocument::parse_bytes(lone))
    fail("expected lone surrogate failure")
  } catch {
    @base.CorruptFormat(..) => ()
    err => fail("unexpected error: \{Repr(err)}")
  }
  // Encoding mismatch: LE BOM + UTF-16BE declaration.
  let conflict = encode_utf16(
    "<?xml version=\"1.0\" encoding=\"UTF-16BE\"?><r/>", true, true,
  )
  try {
    ignore(@xml.XmlDocument::parse_bytes(conflict))
    fail("expected encoding conflict failure")
  } catch {
    @base.CorruptFormat(..) => ()
    err => fail("unexpected error: \{Repr(err)}")
  }
  // Undefined Windows-1252 byte 0x81.
  try {
    ignore(
      @xml.XmlDocument::parse_bytes(
        b"<?xml version=\"1.0\" encoding=\"windows-1252\"?><r>\x81</r>",
      ),
    )
    fail("expected undefined CP1252 byte failure")
  } catch {
    @base.CorruptFormat(..) => ()
    err => fail("unexpected error: \{Repr(err)}")
  }
}

///|
test "XML escaping, entity unescaping, and surrogate-pair safety" {
  let raw = "a & b < c > d \"e\" 'f' \r\n 😀"
  assert_eq(
    @xml.escape_xml_text(raw),
    "a &amp; b &lt; c &gt; d \"e\" 'f' &#13;\n 😀",
  )
  assert_eq(
    @xml.escape_xml_attr(raw),
    "a &amp; b &lt; c &gt; d &quot;e&quot; &apos;f&apos; &#13;&#10; 😀",
  )
  assert_eq(
    @xml.unescape_xml("&amp;&lt;&gt;&quot;&apos;&#65;&#x1F600;"[:]),
    "&<>\"'A😀",
  )
  let corrupt_refs = ["&#0;", "&#xD800;", "&#x110000;", "&amp", "&#;"]
  for r in corrupt_refs {
    try {
      ignore(@xml.unescape_xml(r[:]))
      fail("expected CorruptFormat for entity: \{r}")
    } catch {
      @base.CorruptFormat(..) => ()
      err => fail("unexpected error for \{r}: \{Repr(err)}")
    }
  }
  try {
    ignore(@xml.unescape_xml("&unknown;"[:]))
    fail("expected UnsupportedConstruct for entity: &unknown;")
  } catch {
    @base.UnsupportedConstruct(..) => ()
    err => fail("unexpected error for &unknown;: \{Repr(err)}")
  }
}

///|
test "surgical text patching preserves unknown extensions, comments, PIs, and CDATA verbatim" {
  let src = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>" +
    "<w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\" xmlns:ext=\"urn:example:unknown\">" +
    "<!-- keep comment --><ext:meta a=\"1\" b='2'><ext:inner><![CDATA[<!DOCTYPE raw>]]></ext:inner></ext:meta>" +
    "<?app-pi keep=\"yes\"?><w:body><w:p><w:r><w:t>Before</w:t></w:r></w:p></w:body></w:document>"
  let doc = @xml.XmlDocument::parse_string(src)
  let mut t_id = -1
  let mut meta_id = -1
  for n in doc.nodes() {
    if n.local_name == "t" {
      t_id = n.id
    } else if n.local_name == "meta" {
      meta_id = n.id
    }
  }
  assert_true(t_id >= 0 && meta_id >= 0)
  let meta_raw_before = doc.raw_slice(meta_id).to_owned()
  let patch = doc.replace_element_text_patch(t_id, "After & <ok> 😀")
  let edited = @xml.apply_text_patches(doc.source(), [patch])
  assert_true(edited.contains("<!-- keep comment -->"))
  assert_true(edited.contains(meta_raw_before))
  assert_true(edited.contains("<?app-pi keep=\"yes\"?>"))
  assert_true(edited.contains("<w:t>After &amp; &lt;ok&gt; 😀</w:t>"))
  let reparsed = @xml.XmlDocument::parse_string(edited)
  assert_eq(reparsed.node(t_id).unwrap().text, "After & <ok> 😀")
  // Reject overlapping patches.
  try {
    ignore(
      @xml.apply_text_patches("abcdef", [
        @xml.XmlPatch::new(start=1, end=4, replacement="x"),
        @xml.XmlPatch::new(start=3, end=5, replacement="y"),
      ]),
    )
    fail("expected overlap error")
  } catch {
    @base.InvalidTarget(..) => ()
    err => fail("unexpected error: \{Repr(err)}")
  }
  // Reject splitting a UTF-16 surrogate pair.
  try {
    ignore(
      @xml.apply_text_patches("<t>😀</t>", [
        @xml.XmlPatch::new(start=4, end=4, replacement="x"),
      ]),
    )
    fail("expected surrogate split rejection")
  } catch {
    @base.InvalidTarget(..) => ()
    err => fail("unexpected error: \{Repr(err)}")
  }
}

///|
test "DTD rejection, depth/node budgets, and cancellation" {
  try {
    ignore(@xml.XmlDocument::parse_string("<!DOCTYPE html><r/>"))
    fail("expected DTD rejection")
  } catch {
    @base.UnsupportedConstruct(..) => ()
    err => fail("unexpected error: \{Repr(err)}")
  }
  let safe_comment = @xml.XmlDocument::parse_string(
    "<r><!-- <!DOCTYPE fake> --><![CDATA[<!DOCTYPE fake>]]></r>",
  )
  assert_eq(safe_comment.root().local_name, "r")
  try {
    ignore(@xml.XmlDocument::parse_string("<a><b><c/></b></a>", max_depth=2))
    fail("expected depth BudgetExceeded")
  } catch {
    @base.BudgetExceeded(..) => ()
    err => fail("unexpected error: \{Repr(err)}")
  }
  let node_budget = @base.Budget::new(
    max_ops=10,
    max_nodes=2,
    max_bytes=1024,
    max_resources=10,
  )
  try {
    ignore(
      @xml.XmlDocument::parse_string("<a><b/><c/></a>", budget=node_budget),
    )
    fail("expected node BudgetExceeded")
  } catch {
    @base.BudgetExceeded(..) => ()
    err => fail("unexpected error: \{Repr(err)}")
  }
  let cancel = @base.CancellationToken::new()
  cancel.cancel(reason="stop")
  try {
    ignore(@xml.XmlDocument::parse_string("<a/>", cancel~))
    fail("expected Cancelled")
  } catch {
    @base.Cancelled(..) => ()
    err => fail("unexpected error: \{Repr(err)}")
  }
}

///|
test "Strict vs Transitional namespace normalization preserves original URI" {
  let strict_w = "http://purl.oclc.org/ooxml/wordprocessingml/main"
  let trans_w = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"
  let strict_s = "http://purl.oclc.org/ooxml/spreadsheetml/main"
  let trans_s = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
  let strict_rel = "http://purl.oclc.org/ooxml/officeDocument/relationships/officeDocument"
  let trans_rel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument"
  assert_eq(@xml.is_strict_namespace(strict_w), true)
  assert_eq(@xml.is_strict_namespace(trans_w), false)
  assert_eq(@xml.classify_ooxml_uri(strict_s), @xml.OoxmlConformance::Strict)
  assert_eq(
    @xml.classify_ooxml_uri(trans_s),
    @xml.OoxmlConformance::Transitional,
  )
  assert_eq(@xml.normalize_ooxml_uri(strict_w), trans_w)
  assert_eq(@xml.normalize_ooxml_uri(strict_s), trans_s)
  assert_eq(@xml.equivalent_ooxml_uri(strict_rel, trans_rel), true)
  let strict_doc = @xml.XmlDocument::parse_string(
    "<w:document xmlns:w=\"\{strict_w}\"/>",
  )
  assert_eq(strict_doc.root().namespace_uri, strict_w)
  assert_eq(strict_doc.root().canonical_namespace_uri(), trans_w)
  assert_eq(strict_doc.root().prefix, Some("w"))
}

///|
test "MCE AlternateContent, Ignorable, and ProcessContent preserve raw XML" {
  let xml_str = "<root xmlns:mc=\"http://schemas.openxmlformats.org/markup-compatibility/2006\"" +
    " xmlns:a14=\"http://schemas.microsoft.com/office/drawing/2010/main\"" +
    " xmlns:f99=\"urn:future:ext\"" +
    " mc:Ignorable=\"a14 f99\" mc:ProcessContent=\"f99:wrap\">" +
    "<mc:AlternateContent>" +
    "<mc:Choice Requires=\"a14\"><choice/></mc:Choice>" +
    "<mc:Fallback><fallback/></mc:Fallback>" +
    "</mc:AlternateContent>" +
    "<f99:skip foo=\"1\"/>" +
    "<f99:wrap><promoted/></f99:wrap>" +
    "<keep f99:attr=\"ignored\"/>" +
    "</root>"
  let doc = @xml.XmlDocument::parse_string(xml_str)
  let eff_with_a14 = @xml.effective_children(doc, 0, [
    "http://schemas.microsoft.com/office/drawing/2010/main",
  ])
  let names_with_a14 = eff_with_a14.map(id => doc.node(id).unwrap().local_name)
  assert_eq(names_with_a14, ["choice", "promoted", "keep"])
  let eff_without_a14 = @xml.effective_children(doc, 0, [])
  let names_without_a14 = eff_without_a14.map(id => {
    doc.node(id).unwrap().local_name
  })
  assert_eq(names_without_a14, ["fallback", "promoted", "keep"])
  // Verify mc:Ignorable attribute detection and untouched raw AlternateContent.
  let keep_node = doc.node(eff_without_a14[2]).unwrap()
  assert_eq(
    @xml.is_ignorable_attribute(doc, keep_node.id, keep_node.attributes[0], []),
    true,
  )
  assert_true(doc.source().contains("<mc:AlternateContent>"))
  assert_true(doc.source().contains("<mc:Choice Requires=\"a14\">"))
  assert_true(doc.source().contains("<mc:Fallback>"))
}

///|
test "MCE MustUnderstand accepts supported/Strict URIs and rejects unknown or unbound prefixes" {
  let strict_w = "http://purl.oclc.org/ooxml/wordprocessingml/main"
  let trans_w = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"
  let doc_ok = @xml.XmlDocument::parse_string(
    "<root xmlns:mc=\"http://schemas.openxmlformats.org/markup-compatibility/2006\" xmlns:w=\"\{strict_w}\" mc:MustUnderstand=\"w\"/>",
  )
  @xml.check_document_must_understand(doc_ok, [trans_w])
  let doc_bad = @xml.XmlDocument::parse_string(
    "<root xmlns:mc=\"http://schemas.openxmlformats.org/markup-compatibility/2006\" xmlns:x=\"urn:unknown:req\" mc:MustUnderstand=\"x\"/>",
  )
  try {
    @xml.check_document_must_understand(doc_bad, [trans_w])
    fail("expected UnsupportedConstruct for unsupported MustUnderstand")
  } catch {
    @base.UnsupportedConstruct(..) => ()
    err => fail("unexpected error: \{Repr(err)}")
  }
  let doc_unbound = @xml.XmlDocument::parse_string(
    "<root xmlns:mc=\"http://schemas.openxmlformats.org/markup-compatibility/2006\" mc:MustUnderstand=\"missing\"/>",
  )
  try {
    @xml.check_must_understand(doc_unbound, 0, [trans_w])
    fail("expected UnsupportedConstruct for unbound MustUnderstand prefix")
  } catch {
    @base.UnsupportedConstruct(..) => ()
    err => fail("unexpected error: \{Repr(err)}")
  }
}

///|
test "build_opening_tag, build_closing_tag, and verify_fragment_well_formed preserve namespaces" {
  let src = "<w:p xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\">" +
    "<w:t xmlns:x=\"urn:ext:a&amp;b\" xmlns:v=\"urn:vendor:id\" v:uid=\"u-1\" xml:space=\"default\" data-k=\"a&lt;b\">hi</w:t>" +
    "</w:p>"
  let doc = @xml.XmlDocument::parse_string(src)
  let t_id = 1
  let rebuilt = doc.build_opening_tag(t_id, omit_attr_qnames=["xml:space"], extra_attrs=[
    ("xml:space", "preserve"),
  ])
  assert_eq(
    rebuilt, "<w:t xmlns:x=\"urn:ext:a&amp;b\" xmlns:v=\"urn:vendor:id\" v:uid=\"u-1\" data-k=\"a&lt;b\" xml:space=\"preserve\">",
  )
  let split_piece = doc.build_opening_tag(
    t_id,
    omit_attr_qnames=["xml:space"],
    extra_attrs=[("xml:space", "preserve")],
    attr_filter=attr => attr.qualified_name != "v:uid",
  )
  assert_eq(
    split_piece, "<w:t xmlns:x=\"urn:ext:a&amp;b\" xmlns:v=\"urn:vendor:id\" data-k=\"a&lt;b\" xml:space=\"preserve\">",
  )
  assert_eq(doc.build_closing_tag(t_id), "</w:t>")
  // Inherited namespace (`w`) and fragment-local namespace (`x`) pass verification.
  doc.verify_fragment_well_formed(
    0, "<w:r><w:t xml:space=\"preserve\">ok</w:t><x:r xmlns:x=\"urn:local\"><x:t>abc</x:t></x:r></w:r>",
  )
  // Default namespace is also forwarded into verification wrapper.
  let def_doc = @xml.XmlDocument::parse_string(
    "<root xmlns=\"urn:def\"><child/></root>",
  )
  def_doc.verify_fragment_well_formed(0, "<leaf>text</leaf>")
  // Unbound namespace prefix fails verification.
  try {
    doc.verify_fragment_well_formed(0, "<x:r><x:t>abc</x:t></x:r>")
    fail("expected unbound prefix rejection")
  } catch {
    @base.CorruptFormat(..) => ()
    err => fail("unexpected error: \{Repr(err)}")
  }
  // Malformed XML fails verification.
  try {
    doc.verify_fragment_well_formed(0, "<w:r><w:t>abc</w:r></w:t>")
    fail("expected malformed fragment rejection")
  } catch {
    @base.CorruptFormat(..) => ()
    err => fail("unexpected error: \{Repr(err)}")
  }
  // Out-of-bounds node IDs fail with OutOfBounds.
  try {
    ignore(doc.build_opening_tag(99))
    fail("expected OutOfBounds for build_opening_tag")
  } catch {
    @base.OutOfBounds(..) => ()
    err => fail("unexpected error: \{Repr(err)}")
  }
  try {
    ignore(doc.build_closing_tag(99))
    fail("expected OutOfBounds for build_closing_tag")
  } catch {
    @base.OutOfBounds(..) => ()
    err => fail("unexpected error: \{Repr(err)}")
  }
  try {
    doc.verify_fragment_well_formed(99, "<w:r/>")
    fail("expected OutOfBounds for verify_fragment_well_formed")
  } catch {
    @base.OutOfBounds(..) => ()
    err => fail("unexpected error: \{Repr(err)}")
  }
}

///|
test "resolve_tag_context and verify_fragment_semantic handle prefixed, shadowed, and inherited namespaces" {
  let trans_s = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
  let strict_s = "http://purl.oclc.org/ooxml/spreadsheetml/main"
  let trans_w = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"
  // 1. Prefixed SpreadsheetML parent with shadowed default namespace `urn:custom`.
  let prefixed_doc = @xml.XmlDocument::parse_string(
    "<x:row xmlns:x=\"\{trans_s}\" xmlns=\"urn:custom\" r=\"1\"/>",
  )
  assert_eq(prefixed_doc.resolve_tag_context(0, trans_s), ("x:", ""))
  prefixed_doc.verify_fragment_semantic(
    0,
    "<x:c r=\"B1\"><x:v>77</x:v></x:c>",
    expected_canonical_ns=trans_s,
  )
  try {
    prefixed_doc.verify_fragment_semantic(
      0,
      "<c r=\"B1\"><v>77</v></c>",
      expected_canonical_ns=trans_s,
    )
    fail("expected rejection for shadowed default namespace child <c>")
  } catch {
    @base.InvalidTarget(reason~) => {
      assert_true(reason.contains("<c>"))
      assert_true(reason.contains("urn:custom"))
      assert_true(reason.contains(trans_s))
    }
    err => fail("unexpected error: \{Repr(err)}")
  }
  // Reject when a later top-level sibling resolves to the wrong namespace.
  try {
    prefixed_doc.verify_fragment_semantic(
      0,
      "<x:c r=\"A1\"/><c r=\"B1\"/>",
      expected_canonical_ns=trans_s,
    )
    fail("expected rejection for second sibling in wrong namespace")
  } catch {
    @base.InvalidTarget(..) => ()
    err => fail("unexpected error: \{Repr(err)}")
  }
  // Strict parent prefix also matches canonical Transitional target.
  let strict_prefixed_doc = @xml.XmlDocument::parse_string(
    "<s:row xmlns:s=\"\{strict_s}\" xmlns=\"urn:custom\" r=\"1\"/>",
  )
  assert_eq(strict_prefixed_doc.resolve_tag_context(0, trans_s), ("s:", ""))
  strict_prefixed_doc.verify_fragment_semantic(
    0,
    "<s:c r=\"B1\"><s:v>77</s:v></s:c>",
    expected_canonical_ns=trans_s,
  )
  // 2. Shadowed default namespace with NO bound SpreadsheetML prefix.
  let shadowed_doc = @xml.XmlDocument::parse_string(
    "<row xmlns=\"urn:custom\"/>",
  )
  let (def_prefix, def_xmlns) = shadowed_doc.resolve_tag_context(0, trans_s)
  assert_eq((def_prefix, def_xmlns), ("", " xmlns=\"\{trans_s}\""))
  shadowed_doc.verify_fragment_semantic(
    0,
    "<\{def_prefix}c\{def_xmlns} r=\"A1\"><\{def_prefix}v>1</\{def_prefix}v></\{def_prefix}c>",
    expected_canonical_ns=trans_s,
  )
  // Respects preferred_ns_uri (Strict OOXML) and escapes XML attribute characters.
  let (strict_prefix, strict_xmlns) = shadowed_doc.resolve_tag_context(
    0,
    trans_s,
    preferred_ns_uri=strict_s,
  )
  assert_eq((strict_prefix, strict_xmlns), ("", " xmlns=\"\{strict_s}\""))
  shadowed_doc.verify_fragment_semantic(
    0,
    "<\{strict_prefix}c\{strict_xmlns} r=\"A1\"><\{strict_prefix}v>2</\{strict_prefix}v></\{strict_prefix}c>",
    expected_canonical_ns=trans_s,
  )
  let (_, escaped_xmlns) = shadowed_doc.resolve_tag_context(
    0,
    "urn:a&b",
    preferred_ns_uri="urn:a&b",
  )
  assert_eq(escaped_xmlns, " xmlns=\"urn:a&amp;b\"")
  try {
    shadowed_doc.verify_fragment_semantic(
      0,
      "<c r=\"A1\"><v>1</v></c>",
      expected_canonical_ns=trans_s,
    )
    fail("expected rejection for un-redeclared child under urn:custom")
  } catch {
    @base.InvalidTarget(..) => ()
    err => fail("unexpected error: \{Repr(err)}")
  }
  // 3. Default SpreadsheetML `<row>` and inherited prefixed `<w:p>`.
  let default_doc = @xml.XmlDocument::parse_string(
    "<row xmlns=\"\{trans_s}\"/>",
  )
  assert_eq(default_doc.resolve_tag_context(0, trans_s), ("", ""))
  default_doc.verify_fragment_semantic(
    0,
    "<c r=\"A1\"><v>3</v></c>",
    expected_canonical_ns=trans_s,
  )
  let word_doc = @xml.XmlDocument::parse_string(
    "<w:document xmlns:w=\"\{trans_w}\"><w:body><w:p/></w:body></w:document>",
  )
  assert_eq(word_doc.resolve_tag_context(2, trans_w), ("w:", ""))
  word_doc.verify_fragment_semantic(
    2,
    "<w:r><w:t>ok</w:t></w:r>",
    expected_canonical_ns=trans_w,
  )
  // 4. Fallback priority: default binding over non-empty prefixes, then alphabetically first prefix.
  let ext_with_default = @xml.XmlDocument::parse_string(
    "<ext:box xmlns:ext=\"urn:ext\" xmlns=\"\{trans_s}\" xmlns:a=\"\{trans_s}\"/>",
  )
  assert_eq(ext_with_default.resolve_tag_context(0, trans_s), ("", ""))
  let ext_with_prefixes = @xml.XmlDocument::parse_string(
    "<ext:box xmlns:ext=\"urn:ext\" xmlns:z=\"\{trans_s}\" xmlns:a=\"\{trans_s}\"/>",
  )
  assert_eq(ext_with_prefixes.resolve_tag_context(0, trans_s), ("a:", ""))
  // 5. Out-of-bounds checks.
  try {
    ignore(prefixed_doc.resolve_tag_context(99, trans_s))
    fail("expected OutOfBounds for resolve_tag_context")
  } catch {
    @base.OutOfBounds(..) => ()
    err => fail("unexpected error: \{Repr(err)}")
  }
  try {
    prefixed_doc.verify_fragment_semantic(
      99,
      "<x:c/>",
      expected_canonical_ns=trans_s,
    )
    fail("expected OutOfBounds for verify_fragment_semantic")
  } catch {
    @base.OutOfBounds(..) => ()
    err => fail("unexpected error: \{Repr(err)}")
  }
}
