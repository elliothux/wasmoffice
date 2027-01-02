///|
/// R05 verification tests: O(log P) clean-prefix skip for `DocxPaginator`.

///|
fn make_r05_single_para_per_page_doc(
  page_count : Int32,
  edits : Map[Int32, String],
  rev : UInt64,
) -> @docx.DocxLayoutDoc raise @base.CoreError {
  let style = body_style("Primary", 12.0)
  let sec : @docx.SectionLayoutSpec = {
    ..@docx.SectionLayoutSpec::default(),
    page_width: 420.0,
    page_height: 220.0,
    margin_top: 20.0,
    margin_bottom: 20.0,
    margin_left_odd: 24.0,
    margin_right_odd: 24.0,
    margin_left_even: 24.0,
    margin_right_even: 24.0,
    header_template: "H",
    footer_template: "P {PAGE}/{NUMPAGES}",
    header_style: style,
    footer_style: style,
  }
  let blocks : Array[@docx.LayoutBlock] = []
  for p in 0..<page_count {
    let text = match edits.get(p) {
      Some(t) => t
      None => "Page \{p} line."
    }
    blocks.push(
      @docx.Paragraph(
        id=@base.NodeId::new((p + 1).to_uint64()),
        text~,
        style~,
        space_before=0.0,
        space_after=160.0,
        first_line_indent=0.0,
        keep_next=false,
        keep_lines=false,
        footnotes=[],
        floats=[],
        revision=rev,
      ),
    )
  }
  @docx.DocxLayoutDoc::from_blocks(
    ReadOnlyArray::from_array(blocks),
    initial_section=sec,
    doc_revision=rev,
  )
}

///|
test "r05_clean_prefix_skip_scales_o_log_p_at_50_500_2000_pages" {
  let env = base_env()
  let checks : Array[(Int32, Int32)] = []
  for page_count in [50, 500, 2000] {
    let doc0 = make_r05_single_para_per_page_doc(page_count, Map([]), 1UL)
    let inc = @docx.DocxPaginator::new()
    let cold = @docx.DocxPaginator::new()
    let init = inc.paginate_cold(doc0, env)
    assert_eq(init.page_count(), page_count)
    let last_idx = page_count - 1
    let edits : Map[Int32, String] = Map([])
    edits[last_idx] = "Edited last page."
    let doc1 = make_r05_single_para_per_page_doc(page_count, edits, 2UL)
    let out1 = inc.paginate_incremental(doc1, env, {
      dirty_block_ids: [@base.NodeId::new((last_idx + 1).to_uint64())],
      env_changed: false,
      structural_change_from: None,
    })
    let ref1 = cold.paginate_cold(doc1, env)
    assert_pages_exact_eq(out1, ref1, "r05-last-edit-\{page_count}")
    assert_true(
      out1.stats.prefix_checked_pages <=
      (if page_count >= 2000 { 16 } else { 15 }),
      msg="p=\{page_count}: prefix_checked_pages=\{out1.stats.prefix_checked_pages}",
    )
    assert_true(out1.stats.relayed_pages <= 2)
    assert_true(out1.stats.reused_pages >= page_count - 2)
    assert_true(out1.stats.visited_blocks <= 3)
    checks.push((page_count, out1.stats.prefix_checked_pages))
    println(
      "R05 PREFIX p=\{page_count}: prefix_checked_pages=\{out1.stats.prefix_checked_pages} relayed=\{out1.stats.relayed_pages} reused=\{out1.stats.reused_pages} visited=\{out1.stats.visited_blocks}",
    )
  }
  assert_eq(checks.length(), 3)
}

///|
test "r05_prefix_skip_matches_cold_across_positions_multipoint_env_and_budget" {
  let env = base_env()
  let page_count = 60
  let doc0 = make_r05_single_para_per_page_doc(page_count, Map([]), 1UL)
  let positions : Array[(String, Array[Int32])] = [
    ("start", [0]),
    ("middle", [29]),
    ("end", [59]),
    ("multipoint", [10, 40]),
  ]
  for tc in positions {
    let (label, dirty_indices) = tc
    let inc = @docx.DocxPaginator::new()
    let cold = @docx.DocxPaginator::new()
    let _ = inc.paginate_cold(doc0, env)
    let edits : Map[Int32, String] = Map([])
    let dirty_ids : Array[@base.NodeId] = []
    for idx in dirty_indices {
      edits[idx] = "Edited \{label} \{idx}."
      dirty_ids.push(@base.NodeId::new((idx + 1).to_uint64()))
    }
    let doc1 = make_r05_single_para_per_page_doc(page_count, edits, 2UL)
    let out1 = inc.paginate_incremental(doc1, env, {
      dirty_block_ids: dirty_ids,
      env_changed: false,
      structural_change_from: None,
    })
    let ref1 = cold.paginate_cold(doc1, env)
    assert_pages_exact_eq(out1, ref1, "r05-\{label}")
    if label == "multipoint" {
      // Binary search skips 0..8, checks pull-back boundary 9 + dirty 10, jumps to 39 + 40, suffix skip 41..59.
      assert_true(out1.stats.prefix_checked_pages < 45)
      assert_true(out1.stats.relayed_pages <= 4)
      assert_true(out1.stats.reused_pages >= page_count - 4)
    } else {
      assert_true(out1.stats.prefix_checked_pages <= 15)
      assert_true(out1.stats.relayed_pages <= 2)
      assert_true(out1.stats.reused_pages >= page_count - 2)
    }
  }

  // Font env change must fall back cleanly and match cold pagination.
  let inc_env = @docx.DocxPaginator::new()
  let cold_env = @docx.DocxPaginator::new()
  let _ = inc_env.paginate_cold(doc0, env)
  let swapped_env = env.with_face(
    make_face(1UL, 2UL, "Primary", 0x20U, 0x7EU, 750),
  )
  let edits_env : Map[Int32, String] = Map([])
  edits_env[50] = "Env changed edit."
  let doc_env = make_r05_single_para_per_page_doc(page_count, edits_env, 2UL)
  let out_env = inc_env.paginate_incremental(doc_env, swapped_env, {
    dirty_block_ids: [@base.NodeId::new(51UL)],
    env_changed: true,
    structural_change_from: None,
  })
  let ref_env = cold_env.paginate_cold(doc_env, swapped_env)
  assert_pages_exact_eq(out_env, ref_env, "r05-env-change")

  // Budget pause + resume on 500-page doc with last-page edit stays O(log P).
  let big_pages = 500
  let big0 = make_r05_single_para_per_page_doc(big_pages, Map([]), 1UL)
  let inc_bud = @docx.DocxPaginator::new()
  let cold_bud = @docx.DocxPaginator::new()
  let _ = inc_bud.paginate_cold(big0, env)
  let big_edits : Map[Int32, String] = Map([])
  big_edits[big_pages - 2] = "Line A\nLine B\nLine C\nLine D\nLine E\nLine F\nLine G\nLine H\nLine I\nLine J\nLine K\nLine L"
  let big1 = make_r05_single_para_per_page_doc(big_pages, big_edits, 2UL)
  let budget : @docx.PaginationBudget = { max_pages: 1, max_blocks: 0, }
  let mut cur = inc_bud.paginate_incremental(
    big1,
    env,
    {
      dirty_block_ids: [@base.NodeId::new((big_pages - 1).to_uint64())],
      env_changed: false,
      structural_change_from: None,
    },
    budget~,
  )
  let mut pauses = 0
  while true {
    match cur.stats.status {
      @docx.Complete => break
      @docx.Incomplete(task_identity~, resume_page_index~, resume_state~, ..) => {
        pauses += 1
        assert_true(pauses <= 10)
        cur = inc_bud.resume_pagination(
          big1,
          env,
          resume_page_index,
          resume_state,
          budget~,
          task_id=Some(task_identity.task_id),
        )
      }
    }
  }
  assert_true(pauses >= 1, msg="expected at least one budget pause")
  assert_true(
    cur.stats.prefix_checked_pages <= 25,
    msg="budget resume prefix_checked_pages=\{cur.stats.prefix_checked_pages}",
  )
  let ref_bud = cold_bud.paginate_cold(big1, env)
  assert_pages_exact_eq(cur, ref_bud, "r05-budget-resume")
}

///|
test "r05_prefix_skip_handles_cross_page_para_keep_next_and_footnote_carry" {
  let env = base_env()
  let style = body_style("Primary", 12.0)
  let sec : @docx.SectionLayoutSpec = {
    ..@docx.SectionLayoutSpec::default(),
    page_width: 420.0,
    page_height: 160.0,
    margin_top: 20.0,
    margin_bottom: 20.0,
    margin_left_odd: 24.0,
    margin_right_odd: 24.0,
    margin_left_even: 24.0,
    margin_right_even: 24.0,
  }
  // 1. Cross-page paragraph spanning 3 pages.
  let long_buf = StringBuilder()
  for i in 0..<24 {
    if i > 0 {
      long_buf.write_char('\n')
    }
    long_buf.write_string("Span line \{i}")
  }
  let make_span_doc = (span_text : String, rev : UInt64) => {
    let blocks : Array[@docx.LayoutBlock] = []
    for i in 0..<10 {
      blocks.push(
        @docx.Paragraph(
          id=@base.NodeId::new((i + 1).to_uint64()),
          text="Lead \{i}",
          style~,
          space_before=0.0,
          space_after=100.0,
          first_line_indent=0.0,
          keep_next=false,
          keep_lines=false,
          footnotes=[],
          floats=[],
          revision=rev,
        ),
      )
    }
    blocks.push(
      @docx.Paragraph(
        id=@base.NodeId::new(11UL),
        text=span_text,
        style~,
        space_before=0.0,
        space_after=0.0,
        first_line_indent=0.0,
        keep_next=false,
        keep_lines=false,
        footnotes=[],
        floats=[],
        revision=rev,
      ),
    )
    blocks.push(
      @docx.Paragraph(
        id=@base.NodeId::new(12UL),
        text="Tail after span",
        style~,
        space_before=0.0,
        space_after=0.0,
        first_line_indent=0.0,
        keep_next=false,
        keep_lines=false,
        footnotes=[],
        floats=[],
        revision=rev,
      ),
    )
    try! @docx.DocxLayoutDoc::from_blocks(
      ReadOnlyArray::from_array(blocks),
      initial_section=sec,
      doc_revision=rev,
    )
  }
  let span_inc = @docx.DocxPaginator::new()
  let span_cold = @docx.DocxPaginator::new()
  let span0 = span_inc.paginate_cold(
    make_span_doc(long_buf.to_string(), 1UL),
    env,
  )
  assert_true(span0.page_count() >= 12)
  let edited_span = long_buf.to_string() + "\nExtra line A\nExtra line B"
  let span_doc1 = make_span_doc(edited_span, 2UL)
  let span_out = span_inc.paginate_incremental(span_doc1, env, {
    dirty_block_ids: [@base.NodeId::new(11UL)],
    env_changed: false,
    structural_change_from: None,
  })
  let span_ref = span_cold.paginate_cold(span_doc1, env)
  assert_pages_exact_eq(span_out, span_ref, "r05-cross-page-span")

  // 2. keep_next predecessor pullback when the target block grows taller.
  let make_kn_doc = (target_text : String, rev : UInt64) => {
    let blocks : Array[@docx.LayoutBlock] = []
    for i in 0..<8 {
      blocks.push(
        @docx.Paragraph(
          id=@base.NodeId::new((i + 1).to_uint64()),
          text="Before \{i}",
          style~,
          space_before=0.0,
          space_after=100.0,
          first_line_indent=0.0,
          keep_next=false,
          keep_lines=false,
          footnotes=[],
          floats=[],
          revision=rev,
        ),
      )
    }
    blocks.push(
      @docx.Paragraph(
        id=@base.NodeId::new(9UL),
        text="KeepNext Heading",
        style~,
        space_before=0.0,
        space_after=0.0,
        first_line_indent=0.0,
        keep_next=true,
        keep_lines=false,
        footnotes=[],
        floats=[],
        revision=rev,
      ),
    )
    blocks.push(
      @docx.Paragraph(
        id=@base.NodeId::new(10UL),
        text=target_text,
        style~,
        space_before=0.0,
        space_after=0.0,
        first_line_indent=0.0,
        keep_next=false,
        keep_lines=false,
        footnotes=[],
        floats=[],
        revision=rev,
      ),
    )
    try! @docx.DocxLayoutDoc::from_blocks(
      ReadOnlyArray::from_array(blocks),
      initial_section=sec,
      doc_revision=rev,
    )
  }
  let kn_inc = @docx.DocxPaginator::new()
  let kn_cold = @docx.DocxPaginator::new()
  let _ = kn_inc.paginate_cold(make_kn_doc("Short body", 1UL), env)
  let kn_doc1 = make_kn_doc(
    "Tall line 1\nTall line 2\nTall line 3\nTall line 4\nTall line 5\nTall line 6\nTall line 7\nTall line 8\nTall line 9",
    2UL,
  )
  let kn_out = kn_inc.paginate_incremental(kn_doc1, env, {
    dirty_block_ids: [@base.NodeId::new(10UL)],
    env_changed: false,
    structural_change_from: None,
  })
  let kn_ref = kn_cold.paginate_cold(kn_doc1, env)
  assert_pages_exact_eq(kn_out, kn_ref, "r05-keep-next-pullback")

  // 3. Footnote carry pullback when previous page spills a footnote into the dirty page.
  let make_fn_doc = (tail_text : String, rev : UInt64) => {
    let blocks : Array[@docx.LayoutBlock] = []
    for i in 0..<8 {
      blocks.push(
        @docx.Paragraph(
          id=@base.NodeId::new((i + 1).to_uint64()),
          text="Fill \{i}",
          style~,
          space_before=0.0,
          space_after=100.0,
          first_line_indent=0.0,
          keep_next=false,
          keep_lines=false,
          footnotes=[],
          floats=[],
          revision=rev,
        ),
      )
    }
    blocks.push(
      @docx.Paragraph(
        id=@base.NodeId::new(9UL),
        text="L1\nL2\nL3\nL4\nL5\nL6\nL7",
        style~,
        space_before=0.0,
        space_after=0.0,
        first_line_indent=0.0,
        keep_next=false,
        keep_lines=false,
        footnotes=[
          {
            id: 77UL,
            text: "Carry note line 1\nCarry note line 2\nCarry note line 3",
            style,
            revision: rev,
          },
        ],
        floats=[],
        revision=rev,
      ),
    )
    blocks.push(
      @docx.Paragraph(
        id=@base.NodeId::new(10UL),
        text=tail_text,
        style~,
        space_before=0.0,
        space_after=0.0,
        first_line_indent=0.0,
        keep_next=false,
        keep_lines=false,
        footnotes=[],
        floats=[],
        revision=rev,
      ),
    )
    try! @docx.DocxLayoutDoc::from_blocks(
      ReadOnlyArray::from_array(blocks),
      initial_section=sec,
      doc_revision=rev,
    )
  }
  let fn_inc = @docx.DocxPaginator::new()
  let fn_cold = @docx.DocxPaginator::new()
  let fn0 = fn_inc.paginate_cold(make_fn_doc("After note", 1UL), env)
  // Confirm the footnote actually carried across a page boundary.
  let mut saw_carry = false
  for i in 0..<fn0.page_count() {
    if !fn0.page_at(i).exit_state.pending_footnote_ids.is_empty() {
      saw_carry = true
    }
  }
  assert_true(saw_carry, msg="expected carried footnote in fixture")
  let fn_doc1 = make_fn_doc("After note edited\nSecond line", 2UL)
  let fn_out = fn_inc.paginate_incremental(fn_doc1, env, {
    dirty_block_ids: [@base.NodeId::new(10UL)],
    env_changed: false,
    structural_change_from: None,
  })
  let fn_ref = fn_cold.paginate_cold(fn_doc1, env)
  assert_pages_exact_eq(fn_out, fn_ref, "r05-footnote-carry")
}

///|
test "r05_chained_keep_next_steps_back_to_chain_head" {
  let env = base_env()
  let style = body_style("Primary", 12.0)
  let sec : @docx.SectionLayoutSpec = {
    ..@docx.SectionLayoutSpec::default(),
    page_width: 420.0,
    page_height: 220.0,
    margin_top: 20.0,
    margin_bottom: 20.0,
    margin_left_odd: 24.0,
    margin_right_odd: 24.0,
    margin_left_even: 24.0,
    margin_right_even: 24.0,
    header_template: "H",
    footer_template: "P {PAGE}/{NUMPAGES}",
    header_style: style,
    footer_style: style,
  }
  let make_chain_doc = (tail_text : String, rev : UInt64) => {
    let blocks : Array[@docx.LayoutBlock] = [
      @docx.Paragraph(
        id=@base.NodeId::new(1UL),
        text="Chain head",
        style~,
        space_before=0.0,
        space_after=160.0,
        first_line_indent=0.0,
        keep_next=true,
        keep_lines=false,
        footnotes=[],
        floats=[],
        revision=rev,
      ),
      @docx.Paragraph(
        id=@base.NodeId::new(2UL),
        text="Chain middle",
        style~,
        space_before=0.0,
        space_after=160.0,
        first_line_indent=0.0,
        keep_next=true,
        keep_lines=false,
        footnotes=[],
        floats=[],
        revision=rev,
      ),
      @docx.Paragraph(
        id=@base.NodeId::new(3UL),
        text=tail_text,
        style~,
        space_before=0.0,
        space_after=0.0,
        first_line_indent=0.0,
        keep_next=false,
        keep_lines=false,
        footnotes=[],
        floats=[],
        revision=rev,
      ),
    ]
    try! @docx.DocxLayoutDoc::from_blocks(
      ReadOnlyArray::from_array(blocks),
      initial_section=sec,
      doc_revision=rev,
    )
  }
  let inc = @docx.DocxPaginator::new()
  let cold = @docx.DocxPaginator::new()
  let init = inc.paginate_cold(make_chain_doc("Tail one", 1UL), env)
  assert_true(init.page_count() >= 3, msg="expected >= 3 pages for chain")
  assert_eq(init.page_at(0).block_end_idx, 0)
  assert_eq(init.page_at(1).block_end_idx, 1)
  let doc1 = make_chain_doc("Tail edited\nLine 2\nLine 3", 2UL)
  let out = inc.paginate_incremental(doc1, env, {
    dirty_block_ids: [@base.NodeId::new(3UL)],
    env_changed: false,
    structural_change_from: None,
  })
  let ref_out = cold.paginate_cold(doc1, env)
  assert_pages_exact_eq(out, ref_out, "r05-chained-keep-next")
}

///|
fn make_p0_03_pullback_section(
  style : @text.TextStyle,
) -> @docx.SectionLayoutSpec {
  {
    ..@docx.SectionLayoutSpec::default(),
    page_width: 420.0,
    page_height: 140.0,
    margin_top: 20.0,
    margin_bottom: 20.0,
    margin_left_odd: 24.0,
    margin_right_odd: 24.0,
    margin_left_even: 24.0,
    margin_right_even: 24.0,
    header_template: "H",
    footer_template: "P {PAGE}/{NUMPAGES}",
    header_style: style,
    footer_style: style,
  }
}

///|
fn make_p0_03_lead_para(
  style : @text.TextStyle,
  space_after : Double,
  rev : UInt64,
) -> @docx.LayoutBlock {
  @docx.Paragraph(
    id=@base.NodeId::new(1UL),
    text="Lead paragraph on page one.",
    style~,
    space_before=0.0,
    space_after~,
    first_line_indent=0.0,
    keep_next=false,
    keep_lines=false,
    footnotes=[],
    floats=[],
    revision=rev,
  )
}

///|
test "p0_03_pullback_reflow_keep_lines_counterexample" {
  let env = base_env()
  let style = body_style("Primary", 12.0)
  let sec = make_p0_03_pullback_section(style)
  let doc0 = @docx.DocxLayoutDoc::from_blocks(
    ReadOnlyArray::from_array([
      make_p0_03_lead_para(style, 62.0, 1UL),
      @docx.Paragraph(
        id=@base.NodeId::new(2UL),
        text="Line one\nLine two\nLine three",
        style~,
        space_before=0.0,
        space_after=0.0,
        first_line_indent=0.0,
        keep_next=false,
        keep_lines=true,
        footnotes=[],
        floats=[],
        revision=1UL,
      ),
    ]),
    initial_section=sec,
    doc_revision=1UL,
  )
  let inc = @docx.DocxPaginator::new()
  let cold = @docx.DocxPaginator::new()
  let init = inc.paginate_cold(doc0, env)
  assert_eq(init.page_count(), 2)
  assert_eq(init.page_at(0).block_end_idx, 0)
  assert_eq(init.page_at(1).block_start_idx, 1)

  let doc1 = @docx.DocxLayoutDoc::from_blocks(
    ReadOnlyArray::from_array([
      make_p0_03_lead_para(style, 62.0, 1UL),
      @docx.Paragraph(
        id=@base.NodeId::new(2UL),
        text="One",
        style~,
        space_before=0.0,
        space_after=0.0,
        first_line_indent=0.0,
        keep_next=false,
        keep_lines=true,
        footnotes=[],
        floats=[],
        revision=2UL,
      ),
    ]),
    initial_section=sec,
    doc_revision=2UL,
  )
  let out = inc.paginate_incremental(doc1, env, {
    dirty_block_ids: [@base.NodeId::new(2UL)],
    env_changed: false,
    structural_change_from: None,
  })
  let ref_out = cold.paginate_cold(doc1, env)
  assert_eq(out.page_count(), 1)
  assert_pages_exact_eq(out, ref_out, "p0-03-keep-lines-pullback")
}

///|
test "p0_03_pullback_reflow_spacing_height_table_footnote_and_float" {
  let env = base_env()
  let style = body_style("Primary", 12.0)
  let tall_style = body_style("Primary", 32.0)
  let sec = make_p0_03_pullback_section(style)

  // (a) space_before reduced pulls paragraph back from page 2 to page 1.
  let sb0 = @docx.DocxLayoutDoc::from_blocks(
    ReadOnlyArray::from_array([
      make_p0_03_lead_para(style, 62.0, 1UL),
      @docx.Paragraph(
        id=@base.NodeId::new(2UL),
        text="Spacing test",
        style~,
        space_before=35.0,
        space_after=0.0,
        first_line_indent=0.0,
        keep_next=false,
        keep_lines=false,
        footnotes=[],
        floats=[],
        revision=1UL,
      ),
    ]),
    initial_section=sec,
    doc_revision=1UL,
  )
  let sb_inc = @docx.DocxPaginator::new()
  let sb_cold = @docx.DocxPaginator::new()
  assert_eq(sb_inc.paginate_cold(sb0, env).page_count(), 2)
  let sb1 = @docx.DocxLayoutDoc::from_blocks(
    ReadOnlyArray::from_array([
      make_p0_03_lead_para(style, 62.0, 1UL),
      @docx.Paragraph(
        id=@base.NodeId::new(2UL),
        text="Spacing test",
        style~,
        space_before=0.0,
        space_after=0.0,
        first_line_indent=0.0,
        keep_next=false,
        keep_lines=false,
        footnotes=[],
        floats=[],
        revision=2UL,
      ),
    ]),
    initial_section=sec,
    doc_revision=2UL,
  )
  let sb_out = sb_inc.paginate_incremental(sb1, env, {
    dirty_block_ids: [@base.NodeId::new(2UL)],
    env_changed: false,
    structural_change_from: None,
  })
  assert_eq(sb_out.page_count(), 1)
  assert_pages_exact_eq(
    sb_out,
    sb_cold.paginate_cold(sb1, env),
    "p0-03-space-before",
  )

  // (b) Next paragraph first-line height reduced pulls back from page 2 to page 1.
  let fh0 = @docx.DocxLayoutDoc::from_blocks(
    ReadOnlyArray::from_array([
      make_p0_03_lead_para(style, 62.0, 1UL),
      @docx.Paragraph(
        id=@base.NodeId::new(2UL),
        text="Tall",
        style=tall_style,
        space_before=0.0,
        space_after=0.0,
        first_line_indent=0.0,
        keep_next=false,
        keep_lines=false,
        footnotes=[],
        floats=[],
        revision=1UL,
      ),
    ]),
    initial_section=sec,
    doc_revision=1UL,
  )
  let fh_inc = @docx.DocxPaginator::new()
  let fh_cold = @docx.DocxPaginator::new()
  assert_eq(fh_inc.paginate_cold(fh0, env).page_count(), 2)
  let fh1 = @docx.DocxLayoutDoc::from_blocks(
    ReadOnlyArray::from_array([
      make_p0_03_lead_para(style, 62.0, 1UL),
      @docx.Paragraph(
        id=@base.NodeId::new(2UL),
        text="Short",
        style~,
        space_before=0.0,
        space_after=0.0,
        first_line_indent=0.0,
        keep_next=false,
        keep_lines=false,
        footnotes=[],
        floats=[],
        revision=2UL,
      ),
    ]),
    initial_section=sec,
    doc_revision=2UL,
  )
  let fh_out = fh_inc.paginate_incremental(fh1, env, {
    dirty_block_ids: [@base.NodeId::new(2UL)],
    env_changed: false,
    structural_change_from: None,
  })
  assert_eq(fh_out.page_count(), 1)
  assert_pages_exact_eq(
    fh_out,
    fh_cold.paginate_cold(fh1, env),
    "p0-03-first-line-height",
  )

  // (c) Table row shrunk pulls table back from page 2 to page 1.
  let make_tbl_doc = (cell_text : String, rev : UInt64) => {
    try! @docx.DocxLayoutDoc::from_blocks(
      ReadOnlyArray::from_array([
        make_p0_03_lead_para(style, 62.0, 1UL),
        @docx.Table(
          id=@base.NodeId::new(2UL),
          header_rows=[],
          body_rows=[
            {
              id: 1UL,
              cells: [
                {
                  text: cell_text,
                  style,
                  revision: rev,
                  grid_span: 1,
                  v_merge: @docx.MergeNone,
                },
              ],
              revision: rev,
            },
          ],
          col_widths=[180.0],
          row_padding=2.0,
          revision=rev,
        ),
      ]),
      initial_section=sec,
      doc_revision=rev,
    )
  }
  let tb_inc = @docx.DocxPaginator::new()
  let tb_cold = @docx.DocxPaginator::new()
  assert_eq(
    tb_inc.paginate_cold(make_tbl_doc("R1\nR2\nR3", 1UL), env).page_count(),
    2,
  )
  let tb1 = make_tbl_doc("R1", 2UL)
  let tb_out = tb_inc.paginate_incremental(tb1, env, {
    dirty_block_ids: [@base.NodeId::new(2UL)],
    env_changed: false,
    structural_change_from: None,
  })
  assert_eq(tb_out.page_count(), 1)
  assert_pages_exact_eq(
    tb_out,
    tb_cold.paginate_cold(tb1, env),
    "p0-03-table-row",
  )

  // (d1) Footnote height reduced pulls carried footnote back from page 2 to page 1.
  let make_fn_pull = (fn_text : String, rev : UInt64) => {
    try! @docx.DocxLayoutDoc::from_blocks(
      ReadOnlyArray::from_array([
        make_p0_03_lead_para(style, 45.0, 1UL),
        @docx.Paragraph(
          id=@base.NodeId::new(2UL),
          text="Note anchor",
          style~,
          space_before=0.0,
          space_after=0.0,
          first_line_indent=0.0,
          keep_next=false,
          keep_lines=false,
          footnotes=[{ id: 91UL, text: fn_text, style, revision: rev, }],
          floats=[],
          revision=rev,
        ),
      ]),
      initial_section=sec,
      doc_revision=rev,
    )
  }
  let fn_inc = @docx.DocxPaginator::new()
  let fn_cold = @docx.DocxPaginator::new()
  assert_eq(
    fn_inc.paginate_cold(make_fn_pull("F1\nF2\nF3\nF4", 1UL), env).page_count(),
    2,
  )
  let fn1 = make_fn_pull("F1", 2UL)
  let fn_out = fn_inc.paginate_incremental(fn1, env, {
    dirty_block_ids: [@base.NodeId::new(2UL)],
    env_changed: false,
    structural_change_from: None,
  })
  assert_eq(fn_out.page_count(), 1)
  assert_pages_exact_eq(
    fn_out,
    fn_cold.paginate_cold(fn1, env),
    "p0-03-footnote-pullback",
  )

  // (d2) Float height reduced pulls carried float back from page 2 to page 1.
  let make_fl_pull = (fl_height : Double, rev : UInt64) => {
    try! @docx.DocxLayoutDoc::from_blocks(
      ReadOnlyArray::from_array([
        make_p0_03_lead_para(style, 45.0, 1UL),
        @docx.Paragraph(
          id=@base.NodeId::new(2UL),
          text="Float anchor",
          style~,
          space_before=0.0,
          space_after=0.0,
          first_line_indent=0.0,
          keep_next=false,
          keep_lines=false,
          footnotes=[],
          floats=[
            {
              id: 92UL,
              width: 40.0,
              height: fl_height,
              align_right: true,
              revision: rev,
            },
          ],
          revision=rev,
        ),
      ]),
      initial_section=sec,
      doc_revision=rev,
    )
  }
  let fl_inc = @docx.DocxPaginator::new()
  let fl_cold = @docx.DocxPaginator::new()
  assert_eq(fl_inc.paginate_cold(make_fl_pull(50.0, 1UL), env).page_count(), 2)
  let fl1 = make_fl_pull(10.0, 2UL)
  let fl_out = fl_inc.paginate_incremental(fl1, env, {
    dirty_block_ids: [@base.NodeId::new(2UL)],
    env_changed: false,
    structural_change_from: None,
  })
  assert_eq(fl_out.page_count(), 1)
  assert_pages_exact_eq(
    fl_out,
    fl_cold.paginate_cold(fl1, env),
    "p0-03-float-pullback",
  )
}
