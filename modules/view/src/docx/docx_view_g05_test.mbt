///|
fn make_face(
  face_id : UInt64,
  version : UInt64,
  family : String,
  start_cp : UInt32,
  end_cp : UInt32,
  advance_units : Int32,
  glyph_id_salt~ : UInt32 = 0U,
  weight~ : Int32 = 400,
  italic~ : Bool = false,
  languages~ : ReadOnlyArray[String] = [],
) -> @fonts.FontFaceMetrics {
  let glyph_map = @fonts.glyph_range_map(
    start_cp,
    end_cp,
    advance_units,
    glyph_id_base=1U,
  )
  @fonts.FontFaceMetrics::new(
    face_id~,
    version~,
    family~,
    weight~,
    italic~,
    units_per_em=1000,
    ascent=800,
    descent=200,
    line_gap=0,
    languages~,
    glyph_map~,
    default_advance_units=Some(advance_units),
    covers_unmapped=false,
    glyph_id_salt~,
  )
}

///|
fn assert_double_bits_eq(
  actual : Double,
  expected : Double,
  label : String,
) -> Unit raise {
  if actual.reinterpret_as_uint64() != expected.reinterpret_as_uint64() {
    fail("\{label}: actual=\{actual} expected=\{expected}")
  }
}

///|
fn assert_glyph_exact_eq(
  a : @text.PositionedGlyph,
  b : @text.PositionedGlyph,
  label : String,
) -> Unit raise {
  assert_eq(a.face_id, b.face_id, msg="\{label}.face_id")
  assert_eq(a.face_version, b.face_version, msg="\{label}.face_version")
  assert_eq(a.glyph_id, b.glyph_id, msg="\{label}.glyph_id")
  assert_eq(a.cluster, b.cluster, msg="\{label}.cluster")
  assert_double_bits_eq(a.x, b.x, "\{label}.x")
  assert_double_bits_eq(a.y, b.y, "\{label}.y")
  assert_double_bits_eq(a.advance, b.advance, "\{label}.advance")
  assert_eq(a.is_missing, b.is_missing, msg="\{label}.is_missing")
}

///|
fn assert_placed_lines_exact_eq(
  a : ReadOnlyArray[@docx.PlacedLine],
  b : ReadOnlyArray[@docx.PlacedLine],
  label : String,
) -> Unit raise {
  assert_eq(a.length(), b.length(), msg="\{label}.len")
  for i in 0..<a.length() {
    let la = a[i]
    let lb = b[i]
    let lp = "\{label}[\{i}]"
    assert_eq(la.block_id, lb.block_id, msg="\{lp}.block_id")
    assert_eq(la.kind, lb.kind, msg="\{lp}.kind")
    assert_double_bits_eq(la.x, lb.x, "\{lp}.x")
    assert_double_bits_eq(la.y, lb.y, "\{lp}.y")
    assert_double_bits_eq(la.width, lb.width, "\{lp}.width")
    assert_double_bits_eq(la.height, lb.height, "\{lp}.height")
    assert_eq(la.line.start_utf16, lb.line.start_utf16, msg="\{lp}.start_utf16")
    assert_eq(la.line.end_utf16, lb.line.end_utf16, msg="\{lp}.end_utf16")
    assert_double_bits_eq(la.line.width, lb.line.width, "\{lp}.line.width")
    assert_double_bits_eq(la.line.ascent, lb.line.ascent, "\{lp}.line.ascent")
    assert_double_bits_eq(
      la.line.descent,
      lb.line.descent,
      "\{lp}.line.descent",
    )
    assert_double_bits_eq(la.line.height, lb.line.height, "\{lp}.line.height")
    assert_eq(la.line.bidi_levels, lb.line.bidi_levels, msg="\{lp}.bidi_levels")
    assert_eq(
      la.line.glyph_utf16_lens,
      lb.line.glyph_utf16_lens,
      msg="\{lp}.glyph_utf16_lens",
    )
    assert_eq(
      la.line.glyphs.length(),
      lb.line.glyphs.length(),
      msg="\{lp}.glyphs.len",
    )
    for gi in 0..<la.line.glyphs.length() {
      assert_glyph_exact_eq(
        la.line.glyphs[gi],
        lb.line.glyphs[gi],
        "\{lp}.glyph[\{gi}]",
      )
    }
  }
}

///|
fn assert_pages_exact_eq(
  actual : @docx.PaginationOutput,
  expected : @docx.PaginationOutput,
  label : String,
) -> Unit raise {
  assert_eq(
    actual.stats.status,
    @docx.Complete,
    msg="\{label}: actual must be Complete",
  )
  assert_eq(
    expected.stats.status,
    @docx.Complete,
    msg="\{label}: expected must be Complete",
  )
  assert_eq(
    actual.page_count(),
    expected.page_count(),
    msg="\{label}.total_pages",
  )
  for pi in 0..<actual.page_count() {
    let pa = actual.page_at(pi)
    let pb = expected.page_at(pi)
    let pl = "\{label}.page[\{pi}]"
    assert_eq(pa.page_number, pb.page_number, msg="\{pl}.page_number")
    assert_eq(pa.section_index, pb.section_index, msg="\{pl}.section_index")
    assert_eq(pa.entry_state, pb.entry_state, msg="\{pl}.entry_state")
    assert_eq(pa.exit_state, pb.exit_state, msg="\{pl}.exit_state")
    assert_eq(
      pa.block_start_idx,
      pb.block_start_idx,
      msg="\{pl}.block_start_idx",
    )
    assert_eq(pa.block_end_idx, pb.block_end_idx, msg="\{pl}.block_end_idx")
    assert_eq(pa.uses_numpages, pb.uses_numpages, msg="\{pl}.uses_numpages")
    assert_eq(pa.floats.length(), pb.floats.length(), msg="\{pl}.floats.len")
    for fi in 0..<pa.floats.length() {
      let fa = pa.floats[fi]
      let fb = pb.floats[fi]
      assert_eq(fa.float_id, fb.float_id, msg="\{pl}.float[\{fi}].id")
      assert_double_bits_eq(fa.x, fb.x, "\{pl}.float[\{fi}].x")
      assert_double_bits_eq(fa.y, fb.y, "\{pl}.float[\{fi}].y")
      assert_double_bits_eq(fa.width, fb.width, "\{pl}.float[\{fi}].width")
      assert_double_bits_eq(fa.height, fb.height, "\{pl}.float[\{fi}].height")
    }
    assert_placed_lines_exact_eq(
      pa.header_lines,
      pb.header_lines,
      "\{pl}.header",
    )
    assert_placed_lines_exact_eq(pa.body_lines, pb.body_lines, "\{pl}.body")
    assert_placed_lines_exact_eq(
      pa.footnote_lines,
      pb.footnote_lines,
      "\{pl}.footnote",
    )
    assert_placed_lines_exact_eq(
      pa.footer_lines,
      pb.footer_lines,
      "\{pl}.footer",
    )
  }
}

///|
fn body_style(family : String, size : Double) -> @text.TextStyle {
  { ..@text.TextStyle::default(), font_family: family, font_size_pt: size, }
}

///|
fn base_env() -> @fonts.LayoutFontEnv {
  let primary = make_face(1UL, 1UL, "Primary", 0x20U, 0x7EU, 500)
  @fonts.LayoutFontEnv::new(
    primary_family="Primary",
    fallback_families=["CJK"],
    language="en-US",
    faces=[primary],
  )
}

///|
fn para_block(
  id : UInt64,
  text : String,
  style : @text.TextStyle,
  revision : UInt64,
  footnotes~ : ReadOnlyArray[@docx.FootnoteDef] = [],
  floats~ : ReadOnlyArray[@docx.FloatDef] = [],
) -> @docx.LayoutBlock {
  @docx.Paragraph(
    id=@base.NodeId::new(id),
    text~,
    style~,
    space_before=0.0,
    space_after=4.0,
    first_line_indent=0.0,
    keep_next=false,
    keep_lines=false,
    footnotes~,
    floats~,
    revision~,
  )
}

///|
fn make_complex_doc(
  p0_text : String,
  p0_rev : UInt64,
  fn2_text : String,
  fn2_rev : UInt64,
  p1_rev : UInt64,
  tail_text : String,
  tail_rev : UInt64,
) -> @docx.DocxLayoutDoc {
  let p_style = body_style("Primary", 10.0)
  let fn_style = body_style("Primary", 8.0)
  let hf_style = body_style("Primary", 9.0)
  let sec0 : @docx.SectionLayoutSpec = {
    page_width: 420.0,
    page_height: 280.0,
    margin_top: 40.0,
    margin_bottom: 40.0,
    margin_left_odd: 36.0,
    margin_right_odd: 54.0,
    margin_left_even: 54.0,
    margin_right_even: 36.0,
    columns: 1,
    column_gap: 12.0,
    header_template: "Hdr {PAGE}/{NUMPAGES}",
    footer_template: "Page {PAGE} of {NUMPAGES}",
    header_style: hf_style,
    footer_style: hf_style,
  }
  let sec1 : @docx.SectionLayoutSpec = {
    ..sec0,
    columns: 2,
    column_gap: 16.0,
    header_template: "TwoCol {PAGE}/{NUMPAGES}",
  }
  let blocks : Array[@docx.LayoutBlock] = []
  blocks.push(
    para_block(
      1UL,
      p0_text,
      p_style,
      p0_rev,
      footnotes=[
        {
          id: 101UL,
          text: "Footnote one on page 1.",
          style: fn_style,
          revision: 1UL,
        },
      ],
      floats=[
        {
          id: 201UL,
          width: 80.0,
          height: 48.0,
          align_right: true,
          revision: 1UL,
        },
      ],
    ),
  )
  // Fill remainder of page 1 so the anchored footnote on block 2 must carry over.
  for i in 0..<6 {
    let fns : ReadOnlyArray[@docx.FootnoteDef] = if i == 5 {
      [{ id: 102UL, text: fn2_text, style: fn_style, revision: fn2_rev, }]
    } else {
      []
    }
    let rev = if i == 5 { p1_rev } else { 1UL }
    blocks.push(
      para_block(
        (2 + i).to_uint64(),
        "Filler paragraph line alpha beta gamma delta epsilon zeta eta.",
        p_style,
        rev,
        footnotes=fns,
      ),
    )
  }
  // Table spanning >= 3 pages with repeating header row.
  let header_rows : ReadOnlyArray[@docx.TableRowDef] = [
    {
      id: 1000UL,
      cells: [
        {
          text: "ColA",
          style: p_style,
          revision: 1UL,
          grid_span: 1,
          v_merge: @docx.MergeNone,
        },
        {
          text: "ColB",
          style: p_style,
          revision: 1UL,
          grid_span: 1,
          v_merge: @docx.MergeNone,
        },
      ],
      revision: 1UL,
    },
  ]
  let body_rows : Array[@docx.TableRowDef] = []
  for r in 0..<28 {
    body_rows.push({
      id: (2000 + r).to_uint64(),
      cells: [
        {
          text: "R\{r}",
          style: p_style,
          revision: 1UL,
          grid_span: 1,
          v_merge: @docx.MergeNone,
        },
        {
          text: "Value row \{r} table data",
          style: p_style,
          revision: 1UL,
          grid_span: 1,
          v_merge: @docx.MergeNone,
        },
      ],
      revision: 1UL,
    })
  }
  blocks.push(
    @docx.Table(
      id=@base.NodeId::new(50UL),
      header_rows~,
      body_rows=ReadOnlyArray::from_array(body_rows),
      col_widths=[90.0, 220.0],
      row_padding=4.0,
      revision=1UL,
    ),
  )
  // Section break into 2-column layout.
  blocks.push(
    @docx.SectionBreak(id=@base.NodeId::new(60UL), spec=sec1, revision=1UL),
  )
  for i in 0..<18 {
    let bid = (100 + i).to_uint64()
    let text = if i == 17 {
      tail_text
    } else {
      "Column flow item \{i} word one two three four five six."
    }
    let rev = if i == 17 { tail_rev } else { 1UL }
    blocks.push(para_block(bid, text, p_style, rev))
  }
  try! @docx.DocxLayoutDoc::from_blocks(
    ReadOnlyArray::from_array(blocks),
    initial_section=sec0,
    doc_revision=p0_rev + fn2_rev + tail_rev,
  )
}

///|
fn count_pages_with_kind(
  pages : ReadOnlyArray[@docx.PageLayout],
  kind : @docx.PlacedLineKind,
) -> Int32 {
  let mut count = 0
  for page in pages {
    for line in page.body_lines {
      if line.kind == kind {
        count += 1
        break
      }
    }
  }
  count
}

///|
fn has_two_column_x_positions(pages : ReadOnlyArray[@docx.PageLayout]) -> Bool {
  for page in pages {
    if page.section_index == 1 && page.body_lines.length() >= 2 {
      let x0 = page.body_lines[0].x
      for line in page.body_lines {
        if (line.x - x0).abs() > 20.0 {
          return true
        }
      }
    }
  }
  false
}

///|
test "g05_complex_doc_and_multi_dirty_zone" {
  let env = base_env()
  let fn2_v1 = "Carry fn line 1.\nCarry fn line 2.\nCarry fn line 3.\nCarry fn line 4.\nCarry fn line 5.\nCarry fn line 6.\nCarry fn line 7."
  let fn2_v2 = "Carry FN line 1.\nCarry FN line 2.\nCarry FN line 3.\nCarry FN line 4.\nCarry FN line 5.\nCarry FN line 6.\nCarry FN line 7."
  let doc0 = make_complex_doc(
    "Intro paragraph one with float and footnote wrapping text beside the box.",
    1UL, fn2_v1, 1UL, 1UL, "Tail paragraph seventeen end.", 1UL,
  )
  let inc = @docx.DocxPaginator::new()
  let cold = @docx.DocxPaginator::new()
  let out0 = inc.paginate_cold(doc0, env)
  let ref0 = cold.paginate_cold(doc0, env)
  assert_pages_exact_eq(out0, ref0, "initial")
  // Verify repeating table header spans >= 3 pages, float placed, 2-column section active, carry-over footnote occurred.
  let table_header_pages = count_pages_with_kind(
    out0.pages_array(),
    @docx.TableHeader,
  )
  assert_true(table_header_pages >= 3)
  assert_true(out0.page_at(0).floats.length() == 1)
  assert_true(has_two_column_x_positions(out0.pages_array()))
  let mut saw_pending_fn = false
  for pi in 0..<out0.page_count() {
    if !out0.page_at(pi).exit_state.pending_footnote_ids.is_empty() {
      saw_pending_fn = true
      break
    }
  }
  assert_true(saw_pending_fn)
  // (a) Edit paragraph 0.
  let doc1 = make_complex_doc(
    "Intro paragraph TWO with float and footnote wrapping text beside the box.",
    2UL, fn2_v1, 1UL, 1UL, "Tail paragraph seventeen end.", 1UL,
  )
  let out1 = inc.paginate_incremental(doc1, env, {
    dirty_block_ids: [@base.NodeId::new(1UL)],
    env_changed: false,
    structural_change_from: None,
  })
  let ref1 = cold.paginate_cold(doc1, env)
  assert_pages_exact_eq(out1, ref1, "edit-p0")
  assert_true(out1.stats.reused_pages > 0)
  assert_eq(out1.stats.full_summary_rebuilds, 0)
  // (b) Edit carried-over footnote (anchor block 7).
  let doc2 = make_complex_doc(
    "Intro paragraph TWO with float and footnote wrapping text beside the box.",
    2UL, fn2_v2, 2UL, 2UL, "Tail paragraph seventeen end.", 1UL,
  )
  let out2 = inc.paginate_incremental(doc2, env, {
    dirty_block_ids: [@base.NodeId::new(7UL)],
    env_changed: false,
    structural_change_from: None,
  })
  let ref2 = cold.paginate_cold(doc2, env)
  assert_pages_exact_eq(out2, ref2, "edit-footnote")
  assert_true(out2.stats.reused_pages > 0)
  // (c) Edit TWO far-apart paragraphs simultaneously (block 1 and block 117).
  let doc3 = make_complex_doc(
    "Intro paragraph SIX with float and footnote wrapping text beside the box.",
    3UL, fn2_v2, 2UL, 2UL, "Tail paragraph UPDATED end.", 2UL,
  )
  let out3 = inc.paginate_incremental(doc3, env, {
    dirty_block_ids: [@base.NodeId::new(1UL), @base.NodeId::new(117UL)],
    env_changed: false,
    structural_change_from: None,
  })
  let ref3 = cold.paginate_cold(doc3, env)
  assert_pages_exact_eq(out3, ref3, "multi-dirty-zone")
  assert_true(out3.stats.reused_pages >= 2)
  assert_true(out3.stats.relayed_pages >= 2)
  assert_eq(out3.stats.full_summary_rebuilds, 0)
}

///|
test "g05_font_and_env_invalidation_matrix" {
  let style = body_style("Primary", 12.0)
  let sec : @docx.SectionLayoutSpec = {
    ..@docx.SectionLayoutSpec::default(),
    page_width: 400.0,
    page_height: 180.0,
    margin_top: 30.0,
    margin_bottom: 30.0,
    margin_left_odd: 30.0,
    margin_right_odd: 30.0,
    margin_left_even: 30.0,
    margin_right_even: 30.0,
    header_template: "H {PAGE}/{NUMPAGES}",
    footer_template: "F {PAGE}/{NUMPAGES}",
    header_style: body_style("Primary", 9.0),
    footer_style: body_style("Primary", 9.0),
  }
  let blocks : ReadOnlyArray[@docx.LayoutBlock] = [
    para_block(
      1UL, "Hello world on page one with enough Latin text to fill.", style, 1UL,
    ),
    para_block(
      2UL, "Second paragraph with alpha beta gamma delta epsilon.", style, 1UL,
    ),
    para_block(
      3UL, "Third paragraph stays Latin only for contrast.", style, 1UL,
    ),
    para_block(
      4UL, "Fourth paragraph repeats alpha beta gamma delta.", style, 1UL,
    ),
    para_block(5UL, "Fifth paragraph has CJK 中文测试 chars.", style, 1UL),
    para_block(6UL, "Sixth paragraph closes the test doc cleanly.", style, 1UL),
  ]
  let doc = try! @docx.DocxLayoutDoc::from_blocks(
    blocks,
    initial_section=sec,
    doc_revision=1UL,
  )
  let env0 = base_env()
  let inc = @docx.DocxPaginator::new()
  let cold = @docx.DocxPaginator::new()
  let out0 = inc.paginate_cold(doc, env0)
  let ref0 = cold.paginate_cold(doc, env0)
  assert_pages_exact_eq(out0, ref0, "font-init")
  let mut saw_missing_cjk = false
  for page in out0.pages_array() {
    for line in page.body_lines {
      for g in line.line.glyphs {
        if g.is_missing {
          saw_missing_cjk = true
        }
      }
    }
  }
  assert_true(saw_missing_cjk)
  // (a) Swap primary font (new face_id=2, different advance=550).
  let primary2 = make_face(
    2UL,
    1UL,
    "Primary",
    0x20U,
    0x7EU,
    550,
    glyph_id_salt=10U,
  )
  let env_swap = env0.without_face(1UL).with_face(primary2)
  let out_swap = inc.paginate_incremental(doc, env_swap, {
    dirty_block_ids: [],
    env_changed: true,
    structural_change_from: None,
  })
  let ref_swap = cold.paginate_cold(doc, env_swap)
  assert_pages_exact_eq(out_swap, ref_swap, "swap-primary")
  assert_eq(out_swap.page_at(0).body_lines[0].line.glyphs[0].face_id, 2UL)
  // (b) Complete fallback font covering CJK codepoints.
  let cjk_face = make_face(
    10UL,
    1UL,
    "CJK",
    0x4E00U,
    0x9FFFU,
    900,
    glyph_id_salt=500U,
  )
  let env_cjk = env_swap.with_face(cjk_face)
  let out_cjk = inc.paginate_incremental(doc, env_cjk, {
    dirty_block_ids: [],
    env_changed: true,
    structural_change_from: None,
  })
  let ref_cjk = cold.paginate_cold(doc, env_cjk)
  assert_pages_exact_eq(out_cjk, ref_cjk, "complete-cjk-fallback")
  let mut saw_cjk_face = false
  let mut still_missing = false
  for page in out_cjk.pages_array() {
    for line in page.body_lines {
      for g in line.line.glyphs {
        if g.is_missing {
          still_missing = true
        }
        if g.face_id == 10UL {
          saw_cjk_face = true
        }
      }
    }
  }
  assert_true(saw_cjk_face)
  assert_true(!still_missing)
  // (c) Change language en-US -> fr-FR.
  let env_fr = env_cjk.with_language("fr-FR")
  let out_fr = inc.paginate_incremental(doc, env_fr, {
    dirty_block_ids: [],
    env_changed: true,
    structural_change_from: None,
  })
  let ref_fr = cold.paginate_cold(doc, env_fr)
  assert_pages_exact_eq(out_fr, ref_fr, "lang-fr")
  assert_eq(out_fr.page_at(0).env_language, "fr-FR")
  // (d) Swap same-width, different-glyph primary font (advance stays 550, salt=200U, version=2UL).
  let primary_same_w = make_face(
    2UL,
    2UL,
    "Primary",
    0x20U,
    0x7EU,
    550,
    glyph_id_salt=200U,
  )
  let env_same_w = env_fr.with_face(primary_same_w)
  let out_same_w = inc.paginate_incremental(doc, env_same_w, {
    dirty_block_ids: [],
    env_changed: true,
    structural_change_from: None,
  })
  let ref_same_w = cold.paginate_cold(doc, env_same_w)
  assert_pages_exact_eq(out_same_w, ref_same_w, "same-width-diff-glyph")
  assert_eq(
    out_same_w.page_at(0).body_lines[0].line.glyphs[0].face_version,
    2UL,
  )
  assert_true(
    out_same_w.page_at(0).body_lines[0].line.glyphs[0].glyph_id !=
    out_fr.page_at(0).body_lines[0].line.glyphs[0].glyph_id,
  )
  // (e) Register/update an unrelated font -> zero reshapes and zero relayed pages.
  let unrelated_v1 = make_face(99UL, 1UL, "UnrelatedFamily", 0x20U, 0x7EU, 400)
  let env_unrel1 = env_same_w.with_face(unrelated_v1)
  let out_unrel1 = inc.paginate_incremental(doc, env_unrel1, {
    dirty_block_ids: [],
    env_changed: true,
    structural_change_from: None,
  })
  assert_eq(out_unrel1.stats.reshaped_paragraphs, 0)
  assert_eq(out_unrel1.stats.relayed_pages, 0)
  assert_eq(out_unrel1.stats.reused_pages, out_unrel1.stats.total_pages)
  let ref_unrel1 = cold.paginate_cold(doc, env_unrel1)
  assert_pages_exact_eq(out_unrel1, ref_unrel1, "unrelated-v1")
  let unrelated_v2 = make_face(99UL, 2UL, "UnrelatedFamily", 0x20U, 0x7EU, 777)
  let env_unrel2 = env_unrel1.with_face(unrelated_v2)
  let out_unrel2 = inc.paginate_incremental(doc, env_unrel2, {
    dirty_block_ids: [],
    env_changed: true,
    structural_change_from: None,
  })
  assert_eq(out_unrel2.stats.reshaped_paragraphs, 0)
  assert_eq(out_unrel2.stats.relayed_pages, 0)
  assert_eq(out_unrel2.stats.reused_pages, out_unrel2.stats.total_pages)
  let ref_unrel2 = cold.paginate_cold(doc, env_unrel2)
  assert_pages_exact_eq(out_unrel2, ref_unrel2, "unrelated-v2")
}

///|
fn make_n_page_doc(
  page_count : Int32,
  override_idx : Int32,
  override_text : String,
  override_rev : UInt64,
) -> @docx.DocxLayoutDoc {
  let style = body_style("Primary", 12.0)
  let hf_style = body_style("Primary", 9.0)
  // Body height = 100 - 30 - 30 = 40pt; each 1-line para is 14.4 + 4 = 18.4pt -> exactly 2 paras/page.
  let sec : @docx.SectionLayoutSpec = {
    page_width: 420.0,
    page_height: 100.0,
    margin_top: 30.0,
    margin_bottom: 30.0,
    margin_left_odd: 30.0,
    margin_right_odd: 30.0,
    margin_left_even: 30.0,
    margin_right_even: 30.0,
    columns: 1,
    column_gap: 12.0,
    header_template: "H {PAGE}/{NUMPAGES}",
    footer_template: "F {PAGE}/{NUMPAGES}",
    header_style: hf_style,
    footer_style: hf_style,
  }
  let total_blocks = page_count * 2
  let blocks : Array[@docx.LayoutBlock] = []
  for i in 0..<total_blocks {
    let text = if i == override_idx { override_text } else { "Item \{i} text." }
    let rev = if i == override_idx { override_rev } else { 1UL }
    blocks.push(para_block((i + 1).to_uint64(), text, style, rev))
  }
  try! @docx.DocxLayoutDoc::from_blocks(
    ReadOnlyArray::from_array(blocks),
    initial_section=sec,
    doc_revision=override_rev,
  )
}

///|
fn run_scaling_case(
  page_count : Int32,
  env : @fonts.LayoutFontEnv,
) -> @docx.PaginationStats raise {
  let doc0 = make_n_page_doc(page_count, -1, "", 1UL)
  let inc = @docx.DocxPaginator::new()
  let cold = @docx.DocxPaginator::new()
  let init = inc.paginate_cold(doc0, env)
  assert_eq(init.stats.total_pages, page_count, msg="expected exact page count")
  // Single paragraph edit on page 2 (block index 2 => NodeId 3).
  let doc1 = make_n_page_doc(page_count, 2, "Item 2 edit.", 2UL)
  let out1 = inc.paginate_incremental(doc1, env, {
    dirty_block_ids: [@base.NodeId::new(3UL)],
    env_changed: false,
    structural_change_from: None,
  })
  let ref1 = cold.paginate_cold(doc1, env)
  assert_pages_exact_eq(out1, ref1, "scaling-\{page_count}")
  assert_eq(out1.stats.full_summary_rebuilds, 0)
  assert_eq(out1.stats.stopped_at_page, 2)
  out1.stats
}

///|
test "g05_over_400_pages_scaling_cascade_and_budget_resume" {
  let env = base_env()
  // Part A & B: 50, 200, and 460 pages (> 400 pages, zero truncation!).
  let s50 = run_scaling_case(50, env)
  let s200 = run_scaling_case(200, env)
  let s460 = run_scaling_case(460, env)
  assert_eq(s50.visited_blocks, s200.visited_blocks)
  assert_eq(s200.visited_blocks, s460.visited_blocks)
  assert_eq(s50.relayed_pages, s200.relayed_pages)
  assert_eq(s200.relayed_pages, s460.relayed_pages)
  assert_true(s460.reused_pages > s200.reused_pages)
  assert_true(s200.reused_pages > s50.reused_pages)
  println(
    "SCALING p50: visited=\{s50.visited_blocks} reshaped=\{s50.reshaped_paragraphs} relayed=\{s50.relayed_pages} reused=\{s50.reused_pages} stopped=\{s50.stopped_at_page} rebuilds=\{s50.full_summary_rebuilds}",
  )
  println(
    "SCALING p200: visited=\{s200.visited_blocks} reshaped=\{s200.reshaped_paragraphs} relayed=\{s200.relayed_pages} reused=\{s200.reused_pages} stopped=\{s200.stopped_at_page} rebuilds=\{s200.full_summary_rebuilds}",
  )
  println(
    "SCALING p460: visited=\{s460.visited_blocks} reshaped=\{s460.reshaped_paragraphs} relayed=\{s460.relayed_pages} reused=\{s460.reused_pages} stopped=\{s460.stopped_at_page} rebuilds=\{s460.full_summary_rebuilds}",
  )
  // Edit page 455 (block index 908 => NodeId 909) on 460-page doc.
  let doc460 = make_n_page_doc(460, -1, "", 1UL)
  let p460_inc = @docx.DocxPaginator::new()
  let p460_cold = @docx.DocxPaginator::new()
  let _ = p460_inc.paginate_cold(doc460, env)
  let doc460_edit = make_n_page_doc(460, 908, "Page 455 edit.", 2UL)
  let out455 = p460_inc.paginate_incremental(doc460_edit, env, {
    dirty_block_ids: [@base.NodeId::new(909UL)],
    env_changed: false,
    structural_change_from: None,
  })
  let ref455 = p460_cold.paginate_cold(doc460_edit, env)
  assert_pages_exact_eq(out455, ref455, "page-455-edit")
  assert_true(out455.stats.total_pages == 460)
  assert_eq(out455.stats.reused_pages, 458)
  assert_eq(out455.stats.relayed_pages, 2)
  // Part C: Genuine cross-page cascade (insert 40 lines into page 1).
  let buf = StringBuilder()
  for li in 0..<40 {
    if li > 0 {
      buf.write_char('\n')
    }
    buf.write_string("Cascade line \{li}")
  }
  let cascade_doc0 = make_n_page_doc(50, -1, "", 1UL)
  let casc_inc = @docx.DocxPaginator::new()
  let casc_cold = @docx.DocxPaginator::new()
  let _ = casc_inc.paginate_cold(cascade_doc0, env)
  let cascade_doc1 = make_n_page_doc(50, 0, buf.to_string(), 2UL)
  let casc_out = casc_inc.paginate_incremental(cascade_doc1, env, {
    dirty_block_ids: [@base.NodeId::new(1UL)],
    env_changed: false,
    structural_change_from: None,
  })
  let casc_ref = casc_cold.paginate_cold(cascade_doc1, env)
  assert_pages_exact_eq(casc_out, casc_ref, "cascade-40-lines")
  assert_true(casc_out.stats.total_pages > 50)
  assert_true(casc_out.stats.cascade_pages > 0)
  // Part D: Budget-limited pagination + resume on 460-page doc.
  let bud_pag = @docx.DocxPaginator::new()
  let budget : @docx.PaginationBudget = { max_pages: 40, max_blocks: 0, }
  let mut cur = bud_pag.paginate_cold(doc460, env, budget~)
  let mut chunks = 1
  while true {
    match cur.stats.status {
      @docx.Complete => break
      @docx.Incomplete(resume_page_index~, resume_state~, remaining_blocks~, ..) => {
        assert_true(remaining_blocks >= 0)
        cur = bud_pag.resume_pagination(
          doc460,
          env,
          resume_page_index,
          resume_state,
          budget~,
        )
        chunks += 1
        assert_true(chunks <= 20)
      }
    }
  }
  assert_true(chunks >= 12)
  let unbounded_ref = p460_cold.paginate_cold(doc460, env)
  assert_pages_exact_eq(cur, unbounded_ref, "budget-resume-460")
}

///|
test "g05_document_state_bridge" {
  let env = base_env()
  let style = body_style("Primary", 12.0)
  let sec : @docx.SectionLayoutSpec = {
    ..@docx.SectionLayoutSpec::default(),
    page_width: 400.0,
    page_height: 120.0,
    margin_top: 30.0,
    margin_bottom: 30.0,
    margin_left_odd: 30.0,
    margin_right_odd: 30.0,
    margin_left_even: 30.0,
    margin_right_even: 30.0,
    header_template: "Doc {PAGE}/{NUMPAGES}",
    footer_template: "",
    header_style: body_style("Primary", 9.0),
    footer_style: body_style("Primary", 9.0),
  }
  let paras : Array[@model.Paragraph] = []
  for i in 0..<8 {
    paras.push(
      @model.Paragraph::new(
        id=@base.NodeId::new((i + 1).to_uint64()),
        content_rev=@base.ContentRevision::new(1UL),
        text="Model paragraph \{i} sample content.",
      ),
    )
  }
  let state0 = @model.DocumentState::new(
    paragraphs=paras,
    content_rev=@base.ContentRevision::new(1UL),
  )
  let doc0 = @docx.DocxLayoutDoc::from_document_state(
    state0,
    section=sec,
    default_style=style,
  )
  let inc = @docx.DocxPaginator::new()
  let cold = @docx.DocxPaginator::new()
  let out0 = inc.paginate_cold(doc0, env)
  let ref0 = cold.paginate_cold(doc0, env)
  assert_pages_exact_eq(out0, ref0, "bridge-init")
  let target_id = @base.NodeId::new(4UL)
  guard state0.paragraph_by_id(target_id) is Some(orig) else {
    fail("missing target paragraph")
  }
  let edited = orig.with_edit(
    content_rev=@base.ContentRevision::new(2UL),
    text="Model paragraph 3 updated text.",
    runs=[],
    anchors=[],
    protected_spans=[],
    dirty=true,
  )
  let state1 = state0.replace_paragraph(
    edited,
    content_rev=@base.ContentRevision::new(2UL),
  )
  let doc1 = @docx.DocxLayoutDoc::from_document_state(
    state1,
    section=sec,
    default_style=style,
  )
  let dirty_ids : Array[@base.NodeId] = []
  for id in state1.dirty_paragraph_ids() {
    dirty_ids.push(id)
  }
  assert_true(!dirty_ids.is_empty())
  let out1 = inc.paginate_incremental(doc1, env, {
    dirty_block_ids: dirty_ids,
    env_changed: false,
    structural_change_from: None,
  })
  let ref1 = cold.paginate_cold(doc1, env)
  assert_pages_exact_eq(out1, ref1, "bridge-edit")
  assert_eq(out1.stats.full_summary_rebuilds, 0)
  assert_true(out1.stats.reused_pages > 0)
}

///|
test "g05_resume_preserves_env_changed_same_width_swap" {
  let env0 = base_env()
  let doc = make_n_page_doc(16, -1, "", 1UL)
  let inc = @docx.DocxPaginator::new()
  let cold = @docx.DocxPaginator::new()
  let init = inc.paginate_cold(doc, env0)
  assert_eq(init.stats.total_pages, 16)
  // Swap to same-width font (advance 500) with new version and glyph_id salt.
  let swapped_face = make_face(
    1UL,
    2UL,
    "Primary",
    0x20U,
    0x7EU,
    500,
    glyph_id_salt=200U,
  )
  let swapped_env = env0.with_face(swapped_face)
  let budget : @docx.PaginationBudget = { max_pages: 10, max_blocks: 0, }
  let mut cur = inc.paginate_incremental(
    doc,
    swapped_env,
    { dirty_block_ids: [], env_changed: true, structural_change_from: None, },
    budget~,
  )
  let mut chunks = 1
  while true {
    match cur.stats.status {
      @docx.Complete => break
      @docx.Incomplete(resume_page_index~, resume_state~, ..) => {
        cur = inc.resume_pagination(
          doc,
          swapped_env,
          resume_page_index,
          resume_state,
          budget~,
        )
        chunks += 1
        assert_true(chunks <= 5)
      }
    }
  }
  assert_true(chunks >= 2)
  let expected = cold.paginate_cold(doc, swapped_env)
  assert_pages_exact_eq(cur, expected, "resume-same-width-env")
  let resumed_glyph = cur.page_at(12).body_lines[0].line.glyphs[0]
  let old_glyph = init.page_at(12).body_lines[0].line.glyphs[0]
  assert_eq(resumed_glyph.face_version, 2UL)
  assert_true(resumed_glyph.glyph_id != old_glyph.glyph_id)
}

///|
test "g05_section_break_header_template_edit" {
  let env = base_env()
  let fn2 = "Carry fn line 1.\nCarry fn line 2."
  let doc0 = make_complex_doc(
    "Intro paragraph one with float and footnote wrapping text beside the box.",
    1UL, fn2, 1UL, 1UL, "Tail paragraph seventeen end.", 1UL,
  )
  let inc = @docx.DocxPaginator::new()
  let cold = @docx.DocxPaginator::new()
  let out0 = inc.paginate_cold(doc0, env)
  let sec_break_id = @base.NodeId::new(60UL)
  let next_blocks : Array[@docx.LayoutBlock] = []
  for i in 0..<doc0.block_count() {
    let block = doc0.block_at(i).unwrap()
    match block {
      @docx.SectionBreak(id~, spec~, revision~) if id == sec_break_id =>
        next_blocks.push(
          @docx.SectionBreak(
            id~,
            spec={ ..spec, header_template: "NewSecHdr {PAGE}/{NUMPAGES}", },
            revision=revision + 1UL,
          ),
        )
      _ => next_blocks.push(block)
    }
  }
  let doc1 = @docx.DocxLayoutDoc::from_blocks(
    ReadOnlyArray::from_array(next_blocks),
    initial_section=doc0.initial_section,
    doc_revision=doc0.doc_revision + 1UL,
  )
  let out1 = inc.paginate_incremental(doc1, env, {
    dirty_block_ids: [sec_break_id],
    env_changed: false,
    structural_change_from: None,
  })
  let ref1 = cold.paginate_cold(doc1, env)
  assert_pages_exact_eq(out1, ref1, "section-header-edit")
  assert_eq(out1.stats.full_summary_rebuilds, 0)
  assert_true(out1.stats.reused_pages > 0)
  let mut saw_changed_sec1_hdr = false
  for pi in 0..<out1.page_count() {
    if out1.page_at(pi).section_index == 1 {
      let a = out1.page_at(pi).header_lines[0].line.glyphs[0].glyph_id
      let b = out0.page_at(pi).header_lines[0].line.glyphs[0].glyph_id
      if a != b {
        saw_changed_sec1_hdr = true
      }
    }
  }
  assert_true(saw_changed_sec1_hdr)
}
