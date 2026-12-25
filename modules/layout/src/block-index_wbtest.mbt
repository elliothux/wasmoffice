///|
fn ttf_push_u16(out : Array[Byte], value : Int32) -> Unit {
  let u = value.reinterpret_as_uint()
  out.push(((u >> 8) & 255U).to_byte())
  out.push((u & 255U).to_byte())
}

///|
fn ttf_push_u32(out : Array[Byte], value : UInt32) -> Unit {
  out.push(((value >> 24) & 255U).to_byte())
  out.push(((value >> 16) & 255U).to_byte())
  out.push(((value >> 8) & 255U).to_byte())
  out.push((value & 255U).to_byte())
}

///|
fn ttf_push_zeros(out : Array[Byte], count : Int32) -> Unit {
  for _ in 0..<count {
    out.push(b'\x00')
  }
}

///|
fn ttf_checksum(data : Array[Byte]) -> UInt32 {
  let mut sum = 0U
  let mut i = 0
  while i < data.length() {
    let b0 = data[i].to_uint()
    let b1 = if i + 1 < data.length() { data[i + 1].to_uint() } else { 0U }
    let b2 = if i + 2 < data.length() { data[i + 2].to_uint() } else { 0U }
    let b3 = if i + 3 < data.length() { data[i + 3].to_uint() } else { 0U }
    sum = sum + ((b0 << 24) | (b1 << 16) | (b2 << 8) | b3)
    i += 4
  }
  sum
}

///|
fn test_minimal_ttf() -> Bytes {
  // 8 sorted tables: OS/2, cmap, glyf, head, hhea, hmtx, loca, maxp.
  let os2 : Array[Byte] = []
  ttf_push_u16(os2, 1)
  ttf_push_u16(os2, 500)
  ttf_push_u16(os2, 400)
  ttf_push_u16(os2, 5)
  ttf_push_u16(os2, 0)
  ttf_push_zeros(os2, 52)
  ttf_push_u16(os2, 0x0040)
  ttf_push_u16(os2, 0x0020)
  ttf_push_u16(os2, 0x007e)
  ttf_push_u16(os2, 800)
  ttf_push_u16(os2, -200)
  ttf_push_u16(os2, 200)
  ttf_push_u16(os2, 800)
  ttf_push_u16(os2, 200)
  ttf_push_u32(os2, 1U)
  ttf_push_u32(os2, 0U)
  let cmap : Array[Byte] = []
  ttf_push_u16(cmap, 0)
  ttf_push_u16(cmap, 1)
  ttf_push_u16(cmap, 3)
  ttf_push_u16(cmap, 1)
  ttf_push_u32(cmap, 12U)
  ttf_push_u16(cmap, 4)
  ttf_push_u16(cmap, 32)
  ttf_push_u16(cmap, 0)
  ttf_push_u16(cmap, 4)
  ttf_push_u16(cmap, 4)
  ttf_push_u16(cmap, 1)
  ttf_push_u16(cmap, 0)
  ttf_push_u16(cmap, 0x007e)
  ttf_push_u16(cmap, 0xffff)
  ttf_push_u16(cmap, 0)
  ttf_push_u16(cmap, 0x0020)
  ttf_push_u16(cmap, 0xffff)
  ttf_push_u16(cmap, 0xffe1)
  ttf_push_u16(cmap, 1)
  ttf_push_u16(cmap, 0)
  ttf_push_u16(cmap, 0)
  let glyf : Array[Byte] = []
  ttf_push_zeros(glyf, 4)
  let head : Array[Byte] = []
  ttf_push_u32(head, 0x00010000U)
  ttf_push_u32(head, 0x00010000U)
  ttf_push_u32(head, 0U)
  ttf_push_u32(head, 0x5f0f3cf5U)
  ttf_push_u16(head, 0x000b)
  ttf_push_u16(head, 1000)
  ttf_push_zeros(head, 16)
  ttf_push_u16(head, 0)
  ttf_push_u16(head, -200)
  ttf_push_u16(head, 500)
  ttf_push_u16(head, 800)
  ttf_push_u16(head, 0)
  ttf_push_u16(head, 8)
  ttf_push_u16(head, 2)
  ttf_push_u16(head, 0)
  ttf_push_u16(head, 0)
  let hhea : Array[Byte] = []
  ttf_push_u32(hhea, 0x00010000U)
  ttf_push_u16(hhea, 800)
  ttf_push_u16(hhea, -200)
  ttf_push_u16(hhea, 200)
  ttf_push_u16(hhea, 500)
  ttf_push_zeros(hhea, 6)
  ttf_push_u16(hhea, 1)
  ttf_push_zeros(hhea, 14)
  ttf_push_u16(hhea, 2)
  let hmtx : Array[Byte] = []
  ttf_push_u16(hmtx, 500)
  ttf_push_u16(hmtx, 0)
  ttf_push_u16(hmtx, 500)
  ttf_push_u16(hmtx, 0)
  ttf_push_zeros(hmtx, 94 * 2)
  let loca : Array[Byte] = []
  ttf_push_zeros(loca, 97 * 2)
  let maxp : Array[Byte] = []
  ttf_push_u32(maxp, 0x00010000U)
  ttf_push_u16(maxp, 96)
  ttf_push_zeros(maxp, 26)
  let tables : Array[(Bytes, Array[Byte])] = [
    (b"OS/2", os2),
    (b"cmap", cmap),
    (b"glyf", glyf),
    (b"head", head),
    (b"hhea", hhea),
    (b"hmtx", hmtx),
    (b"loca", loca),
    (b"maxp", maxp),
  ]
  let out : Array[Byte] = []
  ttf_push_u32(out, 0x00010000U)
  ttf_push_u16(out, 8)
  ttf_push_u16(out, 128)
  ttf_push_u16(out, 3)
  ttf_push_u16(out, 0)
  let mut offset = 12 + tables.length() * 16
  let mut head_offset = 0
  for entry in tables {
    let (tag, body) = entry
    if tag == b"head" {
      head_offset = offset
    }
    for i in 0..<4 {
      out.push(tag[i])
    }
    ttf_push_u32(out, ttf_checksum(body))
    ttf_push_u32(out, offset.reinterpret_as_uint())
    ttf_push_u32(out, body.length().reinterpret_as_uint())
    let pad = (4 - body.length() % 4) % 4
    offset += body.length() + pad
  }
  for entry in tables {
    let body = entry.1
    out.append(body)
    let pad = (4 - body.length() % 4) % 4
    ttf_push_zeros(out, pad)
  }
  let adjustment = 0xb1b0afbaU - ttf_checksum(out)
  out[head_offset + 8] = ((adjustment >> 24) & 255U).to_byte()
  out[head_offset + 9] = ((adjustment >> 16) & 255U).to_byte()
  out[head_offset + 10] = ((adjustment >> 8) & 255U).to_byte()
  out[head_offset + 11] = (adjustment & 255U).to_byte()
  Bytes::from_array(out)
}

///|
fn test_layout_probe() -> TextProbe raise @failure.Failure {
  let probe = TextProbe::new()
  ignore(probe.add_font(test_minimal_ttf(), "test-sans"))
  probe
}

///|
fn test_layout_profile() -> Map[String, String] {
  { "*": "test-sans" }
}

///|
fn test_layout_paragraph(
  id : Int32,
  text : String,
  pageBreakBefore~ : Bool = false,
  container~ : Int32 = 0,
  readOnlyReason~ : String = "",
  spans~ : Array[Span]? = None,
) -> Paragraph {
  let style = TextStyle::new("test-sans", 12.0, "000000")
  {
    id,
    container,
    nominalSize: 12.0,
    frame: None,
    spans: spans.unwrap_or([{ node: 1, text, style, drawing: None, field: "", }]),
    defaultTab: 36.0,
    tabs: [],
    decimalSymbol: ".",
    expandSoftBreak: false,
    before: 0.0,
    after: 0.0,
    line: Auto(1.0),
    lineGrid: None,
    eastAsian: None,
    left: 0.0,
    right: 0.0,
    first: 0.0,
    align: "left",
    rtl: false,
    marker: None,
    pageBreakBefore,
    keepLines: false,
    keepNext: false,
    widowControl: false,
    suppressLineNumbers: false,
    readOnlyReason,
  }
}

///|
fn test_layout_flow(
  paragraphs : Array[Paragraph],
  revision~ : Int32 = 1,
  tables~ : Array[Table] = [],
  notes~ : Array[Note] = [],
  headers~ : Map[String, RunningStory] = Map([]),
  footers~ : Map[String, RunningStory] = Map([]),
  differentEven~ : Bool = false,
) -> Flow {
  {
    revision,
    sectionBreaks: [],
    endnotesAt: "docEnd",
    footnotesAt: "pageBottom",
    background: "ffffff",
    pageBorders: PageBorders::new(),
    page: {
      width: 400.0,
      height: 180.0,
      top: 20.0,
      right: 20.0,
      bottom: 20.0,
      left: 20.0,
    },
    pageNumbering: PageNumbering::new(),
    lineNumbering: None,
    bookmarks: Map([]),
    outlineLevels: Map([]),
    columns: Columns::new(),
    paragraphs,
    diagnostics: [],
    tables,
    headers,
    headerDistance: 12.0,
    footers,
    footerDistance: 12.0,
    notes,
    differentFirst: false,
    differentEven,
    additiveSpacing: false,
  }
}

///|
fn assert_layout_parity(actual : Layout, cold : Layout) -> Unit raise {
  assert_eq(actual.pages.length(), cold.pages.length())
  assert_eq(actual.pageSections, cold.pageSections)
  assert_eq(
    Json::array(actual.pages.map(p => p.to_json())),
    Json::array(cold.pages.map(p => p.to_json())),
  )
  assert_eq(
    Json::array(actual.running.map(p => p.to_json())),
    Json::array(cold.running.map(p => p.to_json())),
  )
}

///|
fn assert_avl_invariants(
  node : BlockNode,
) -> (Int32, Int32, Int32, Double) raise {
  match node.kind {
    Leaf(_) => {
      assert_eq(node.height, 1)
      assert_eq(node.blockCount, 1)
      assert_eq(node.nodeCount, 1)
      (1, 1, node.utf16Length, node.reusableHeight)
    }
    Branch(left, right) => {
      assert_true((left.height - right.height).abs() <= 1)
      let (lh, lb, lu, lrh) = assert_avl_invariants(left)
      let (rh, rb, ru, rrh) = assert_avl_invariants(right)
      assert_eq(node.height, 1 + lh.max(rh))
      assert_eq(node.blockCount, lb + rb)
      assert_eq(node.nodeCount, left.nodeCount + right.nodeCount + 1)
      assert_eq(node.utf16Length, lu + ru)
      assert_eq(node.reusableHeight, lrh + rrh)
      assert_eq(
        node.contentHash,
        left.contentHash * right.hashPow + right.contentHash,
      )
      assert_eq(
        node.verifyHash,
        left.verifyHash * right.verifyPow + right.verifyHash,
      )
      assert_eq(node.hashPow, left.hashPow * right.hashPow)
      assert_eq(node.verifyPow, left.verifyPow * right.verifyPow)
      (node.height, node.blockCount, node.utf16Length, node.reusableHeight)
    }
  }
}

///|
fn make_test_position(page : Int32, count : Int32, y : Double) -> PagePosition {
  {
    page,
    lines: 0,
    borders: 0,
    fills: 0,
    cellAreas: 0,
    count,
    y,
    after: 0.0,
    gap: 0.0,
    table: None,
    tableWidths: [],
    anchors: 0,
  }
}

///|
test "BlockIndex maintains AVL balance, subtree aggregates, and split/concat invariants" {
  let empty : BlockIndex = { root: None, }
  assert_eq(empty.block_count(), 0)
  assert_eq(empty.units(), 0)
  for count in [1, 2, 3, 17, 128, 300] {
    let blocks : Array[BodyBlock] = []
    let keys : Array[String] = []
    let positions : Array[PagePosition] = [make_test_position(0, 0, 0.0)]
    let pages : Array[PageFrame] = []
    for i in 0..<count {
      let text = "block-\{i}"
      blocks.push(BodyParagraph(test_layout_paragraph(i + 1, text)))
      keys.push("k:\{text}")
      let page = i / 5
      if page >= pages.length() {
        pages.push({
          width: 400.0,
          height: 180.0,
          lines: [],
          borders: [],
          fills: [],
          pageBorders: [],
          cellAreas: [],
        })
      }
      positions.push(
        make_test_position(page, i + 1, ((i % 5 + 1) * 20).to_double()),
      )
    }
    let idx = BlockIndex::from_keys(
      blocks[:],
      keys[:],
      1,
      positions=Some(positions[:]),
      pages=Some(pages),
    )
    let root = idx.root.unwrap()
    let (h, b, utf16, _) = assert_avl_invariants(root)
    assert_eq(b, count)
    assert_eq(root.nodeCount, 2 * count - 1)
    assert_eq(idx.units(), (2 * count - 1) * BlockIndexNodeUnits)
    assert_eq(idx.source_start(), 0)
    assert_eq(idx.source_end(), utf16)
    // AVL height bound: h <= 2 * ceil(log2(n + 1)) + 1.
    let mut bound = 1
    let mut span = 1
    while span <= count {
      bound += 2
      span *= 2
    }
    assert_true(h <= bound)
    if count >= 17 {
      let left = idx.slice_prefix(7)
      let right = idx.slice_suffix_from(7)
      let joined = left.concat(right)
      ignore(assert_avl_invariants(joined.root.unwrap()))
      assert_eq(joined.block_count(), count)
      assert_eq(joined.source_start(), 0)
      assert_eq(joined.source_end(), utf16)
      assert_true(
        joined.range_digest(3, 14).matches(idx.range_digest(3, 14), true),
      )
      let expected = BlockIndex::from_keys(blocks[3:14], keys[3:14], 1)
      assert_true(
        joined.range_digest(3, 14).matches(expected.range_digest(0, 11), true),
      )
    }
  }
}

///|
test "BlockIndex double-checks exact leaf keys on hash collisions and generation mismatches" {
  let leaf_a = BlockNode::leaf("alpha", 5, 0, 5, 1, 12.0)
  let forced_both = {
    ..BlockNode::leaf("beta!", 5, 0, 5, 1, 12.0),
    contentHash: leaf_a.contentHash,
    verifyHash: leaf_a.verifyHash,
  }
  let idx_a : BlockIndex = { root: Some(leaf_a), }
  let idx_b : BlockIndex = { root: Some(forced_both), }
  assert_eq(idx_a.find_common_prefix(idx_b).0, 0)
  assert_eq(idx_a.find_common_suffix(idx_b, 0).0, 0)
  // Interior contentHash-only collision inside a 16-block tree must stop at leaf 7.
  let leaves_1 : Array[BlockNode] = []
  let leaves_2 : Array[BlockNode] = []
  let mut offset = 0
  for i in 0..<16 {
    let base = BlockNode::leaf("item-\{i}", 6, offset, offset + 6, 1, 10.0)
    leaves_1.push(base)
    if i == 7 {
      let colliding = {
        ..BlockNode::leaf("DIFF-7", 6, offset, offset + 6, 1, 10.0),
        contentHash: base.contentHash,
      }
      leaves_2.push(colliding)
    } else {
      leaves_2.push(base)
    }
    offset += 6
  }
  let t1 : BlockIndex = { root: build_balanced_nodes(leaves_1[:]), }
  let t2 : BlockIndex = { root: build_balanced_nodes(leaves_2[:]), }
  let (prefix, p_cmp) = t1.find_common_prefix(t2)
  assert_eq(prefix, 7)
  assert_true(p_cmp < 16)
  let (suffix, _) = t1.find_common_suffix(t2, prefix)
  assert_eq(suffix, 8)
  // Mixed layout generations must not falsely match when require_generation=true.
  let gen_a : Array[BlockNode] = [
    BlockNode::leaf("x", 1, 0, 1, 1, 10.0),
    BlockNode::leaf("y", 1, 1, 2, 2, 10.0),
    BlockNode::leaf("z", 1, 2, 3, 1, 10.0),
  ]
  let gen_b : Array[BlockNode] = [
    BlockNode::leaf("x", 1, 0, 1, 1, 10.0),
    BlockNode::leaf("y", 1, 1, 2, 1, 10.0),
    BlockNode::leaf("z", 1, 2, 3, 2, 10.0),
  ]
  let ga : BlockIndex = { root: build_balanced_nodes(gen_a[:]), }
  let gb : BlockIndex = { root: build_balanced_nodes(gen_b[:]), }
  assert_eq(ga.find_common_prefix(gb, require_generation=false).0, 3)
  assert_eq(ga.find_common_prefix(gb, require_generation=true).0, 1)
  assert_eq(ga.find_common_suffix(gb, 1, require_generation=true).0, 0)
}

///|
test "BlockIndex applies persistent lazy deltas and materializes shifted positions" {
  let blocks : Array[BodyBlock] = []
  let keys : Array[String] = []
  let base : Array[PagePosition] = [make_test_position(0, 0, 0.0)]
  for i in 0..<12 {
    blocks.push(BodyParagraph(test_layout_paragraph(i + 1, "abcd")))
    keys.push("k:\{i}")
    base.push(make_test_position(i / 3, i + 1, ((i % 3 + 1) * 14).to_double()))
  }
  let original = BlockIndex::from_keys(blocks[:], keys[:], 1)
  let shifted = original.apply_delta(5, 2, 7, source_delta=10)
  let chained = shifted.apply_delta(8, -1, 3, source_delta=4)
  // Persistence: original tree remains untouched.
  for i in 0..<12 {
    assert_eq(original.delta_at(i), (0, 0))
  }
  assert_eq(original.source_start(), 0)
  assert_eq(original.source_end(), 48)
  for i in 0..<5 {
    assert_eq(shifted.delta_at(i), (0, 0))
    assert_eq(chained.delta_at(i), (0, 0))
  }
  for i in 5..<8 {
    assert_eq(shifted.delta_at(i), (2, 7))
    assert_eq(chained.delta_at(i), (2, 7))
  }
  for i in 8..<12 {
    assert_eq(shifted.delta_at(i), (2, 7))
    assert_eq(chained.delta_at(i), (1, 10))
  }
  assert_eq(shifted.source_end(), 58)
  assert_eq(chained.source_end(), 62)
  let materialized = base.copy()
  chained.materialize_tail(0, base, 1, materialized)
  assert_eq(materialized.length(), base.length())
  for i in 0..<=5 {
    assert_eq(materialized[i].page, base[i].page)
    assert_eq(materialized[i].count, base[i].count)
  }
  for i in 6..<=8 {
    assert_eq(materialized[i].page, base[i].page + 2)
    assert_eq(materialized[i].count, base[i].count + 7)
  }
  for i in 9..<=12 {
    assert_eq(materialized[i].page, base[i].page + 1)
    assert_eq(materialized[i].count, base[i].count + 10)
  }
}

///|
test "Incremental pagination matches cold output and defers tail translations across edits" {
  let make_docs = fn(count : Int32) -> Array[Paragraph] {
    let items : Array[Paragraph] = []
    for i in 0..<count {
      items.push(
        test_layout_paragraph(
          i + 1,
          "Line \{i} sample text",
          pageBreakBefore=i > 0 && i % 5 == 0,
        ),
      )
    }
    items
  }
  let probe = test_layout_probe()
  let profile = test_layout_profile()
  let images = Images::new()
  let base_paras = make_docs(40)
  let flow1 = test_layout_flow(base_paras, revision=1)
  let cold1 = paginate(probe, flow1, profile, images)
  assert_eq(cold1.comparedBlocks, 0)
  assert_eq(cold1.translatedPositions, 0)
  assert_eq(cold1.pages.length(), 8)
  // Unchanged rerun hits full reuse with sublinear comparisons.
  let same = paginate(probe, flow1, profile, images)
  assert_eq(same.reusedPages, cold1.pages.length())
  assert_true(same.comparedBlocks > 0 && same.comparedBlocks < 40)
  assert_eq(same.translatedPositions, 0)
  assert_layout_parity(same, cold1)
  // Local edit at paragraph 20: defers tail position updates.
  let edited1 = base_paras.copy()
  edited1[20] = test_layout_paragraph(
    21,
    "Line 20 EDITED text",
    pageBreakBefore=true,
  )
  let flow2 = test_layout_flow(edited1, revision=2)
  let inc2 = paginate(probe, flow2, profile, images)
  let cold2 = paginate(test_layout_probe(), flow2, profile, images)
  assert_true(inc2.reusedPages > 0)
  assert_true(inc2.comparedBlocks > 0 && inc2.comparedBlocks < 40)
  assert_eq(inc2.translatedPositions, 0)
  assert_layout_parity(inc2, cold2)
  // Second local edit after prior deferred tail boundary composes flat shift.
  let edited2 = edited1.copy()
  edited2[23] = test_layout_paragraph(24, "Line 23 SECOND edit")
  let flow3 = test_layout_flow(edited2, revision=3)
  let inc3 = paginate(probe, flow3, profile, images)
  let cold3 = paginate(test_layout_probe(), flow3, profile, images)
  assert_true(inc3.reusedPages > 0)
  assert_true(inc3.comparedBlocks < 40)
  // Prefix [22..=23] materializes (2 entries) plus point lookups; [25..=40] stay deferred.
  assert_true(inc3.translatedPositions < 16)
  assert_layout_parity(inc3, cold3)
  // Third local edit before prior deferred boundary triggers clean rebase.
  let edited3 = edited2.copy()
  edited3[11] = test_layout_paragraph(12, "Line 11 EARLIER edit")
  let flow4 = test_layout_flow(edited3, revision=4)
  let inc4 = paginate(probe, flow4, profile, images)
  let cold4 = paginate(test_layout_probe(), flow4, profile, images)
  assert_true(inc4.reusedPages > 0)
  assert_true(inc4.comparedBlocks < 40)
  assert_layout_parity(inc4, cold4)
  // Insert a page-breaking paragraph in the middle (non-zero page delta).
  let inserted = edited3[0:20].to_owned()
  inserted.push(
    test_layout_paragraph(100, "Inserted page", pageBreakBefore=true),
  )
  inserted.append(edited3[20:].to_owned())
  let flow5 = test_layout_flow(inserted, revision=5)
  let inc5 = paginate(probe, flow5, profile, images)
  let cold5 = paginate(test_layout_probe(), flow5, profile, images)
  assert_eq(inc5.pages.length(), 9)
  assert_true(inc5.reusedPages > 0)
  assert_true(inc5.comparedBlocks < inserted.length())
  assert_layout_parity(inc5, cold5)
}

///|
test "Footnotes, odd/even headers, page-number fields, and floating tables propagate faithfully" {
  let profile = test_layout_profile()
  let images = Images::new()
  let style = TextStyle::new("test-sans", 12.0, "000000")
  // 1. Footnotes disable block cache reuse so reservations always replay.
  let note_probe = test_layout_probe()
  let note_anchor = test_layout_paragraph(
    1,
    "",
    spans=Some([
      { node: 1, text: "Alpha", style, drawing: None, field: "", },
      { node: 2, text: "", style, drawing: None, field: "NOTE:footnote:1", },
    ]),
  )
  let note_body = test_layout_paragraph(
    -1,
    "Footnote body",
    container=-3,
    readOnlyReason="protected-content:note-area",
  )
  let note : Note = {
    kind: "footnote",
    key: "1",
    paragraph: 1,
    node: 2,
    numbering: {
      format: "decimal",
      value: 1L,
      restart: "continuous",
      marker: 0,
    },
    content: [note_body],
  }
  let note_flow1 = test_layout_flow(
    [note_anchor, test_layout_paragraph(2, "Tail")],
    revision=1,
    notes=[note],
  )
  let _ = paginate(note_probe, note_flow1, profile, images)
  let note_flow2 = test_layout_flow(
    [note_anchor, test_layout_paragraph(2, "Tail updated")],
    revision=2,
    notes=[note],
  )
  let note_inc = paginate(note_probe, note_flow2, profile, images)
  let note_cold = paginate(test_layout_probe(), note_flow2, profile, images)
  assert_eq(note_inc.reusedPages, 0)
  assert_eq(note_inc.comparedBlocks, 0)
  assert_layout_parity(note_inc, note_cold)
  // 2. Odd/even headers with different heights prevent invalid parity tail reuse.
  let parity_probe = test_layout_probe()
  let odd_story : RunningStory = {
    paragraphs: [test_layout_paragraph(900, "Odd header")],
    tables: [],
  }
  let even_story : RunningStory = {
    paragraphs: [
      test_layout_paragraph(901, "Even header line 1"),
      test_layout_paragraph(902, "Even header line 2"),
      test_layout_paragraph(903, "Even header line 3"),
    ],
    tables: [],
  }
  let headers = Map([("default", odd_story), ("even", even_story)])
  let p_base : Array[Paragraph] = []
  for i in 0..<12 {
    p_base.push(
      test_layout_paragraph(
        i + 1,
        "Parity \{i}",
        pageBreakBefore=i > 0 && i % 3 == 0,
      ),
    )
  }
  let parity_flow1 = test_layout_flow(
    p_base,
    revision=1,
    headers~,
    differentEven=true,
  )
  let _ = paginate(parity_probe, parity_flow1, profile, images)
  let p_shifted = p_base[0:3].to_owned()
  p_shifted.push(test_layout_paragraph(500, "Extra page", pageBreakBefore=true))
  p_shifted.append(p_base[3:].to_owned())
  let parity_flow2 = test_layout_flow(
    p_shifted,
    revision=2,
    headers~,
    differentEven=true,
  )
  let parity_inc = paginate(parity_probe, parity_flow2, profile, images)
  let parity_cold = paginate(test_layout_probe(), parity_flow2, profile, images)
  assert_eq(parity_inc.pages.length(), 5)
  assert_layout_parity(parity_inc, parity_cold)
  // 3. Body PAGE and NUMPAGES fields update when an earlier edit adds a page.
  let field_probe = test_layout_probe()
  let field_para = test_layout_paragraph(
    3,
    "",
    pageBreakBefore=true,
    spans=Some([
      { node: 1, text: "Page ", style, drawing: None, field: "", },
      { node: 2, text: "", style, drawing: None, field: "PAGE", },
      { node: 3, text: " of ", style, drawing: None, field: "", },
      { node: 4, text: "", style, drawing: None, field: "NUMPAGES", },
    ]),
  )
  let field_flow1 = test_layout_flow(
    [test_layout_paragraph(1, "Intro"), field_para],
    revision=1,
  )
  let field_res1 = paginate(field_probe, field_flow1, profile, images)
  assert_eq(field_res1.pages.length(), 2)
  let field_flow2 = test_layout_flow(
    [
      test_layout_paragraph(1, "Intro"),
      test_layout_paragraph(2, "Added page", pageBreakBefore=true),
      field_para,
    ],
    revision=2,
  )
  let field_inc = paginate(field_probe, field_flow2, profile, images)
  let field_cold = paginate(test_layout_probe(), field_flow2, profile, images)
  assert_eq(field_inc.pages.length(), 3)
  assert_true(
    field_inc.pages[2].lines.any(line => {
      line.display_text().contains("Page 3 of 3")
    }),
  )
  assert_layout_parity(field_inc, field_cold)
  // 4. Floating tables disable block cache reuse so anchors always reflow cleanly.
  let float_probe = test_layout_probe()
  let border : BorderStyle = { style: "single", width: 0.5, color: "000000", }
  let floating : Table = {
    id: 77,
    position: Some({
      horizontal: Offset("margin", 0.0),
      vertical: Offset("margin", 0.0),
      distance: { top: 0.0, right: 0.0, bottom: 0.0, left: 0.0, },
      allowOverlap: true,
    }),
    autoFit: false,
    preferredWidth: PreferredWidth::new(),
    preferredWidths: [[PreferredWidth::new()]],
    headerRows: 0,
    beforeParagraph: 0,
    rows: [[[test_layout_paragraph(200, "Float cell")]]],
    nestedTables: [],
    legacyCellAlignment: false,
    columnSpans: [[1]],
    rowSpans: [[1]],
    widths: [120.0],
    align: "left",
    indent: 0.0,
    borders: {
      horizontal: [[border], [border]],
      vertical: [[border, border]],
      diagonal: None,
    },
    margins: [[{ top: 2.0, right: 2.0, bottom: 2.0, left: 2.0, }]],
    heights: [0.0],
    exactHeights: [false],
    splitRows: [true],
    fills: [[""]],
    verticalAligns: [["top"]],
    verticalCells: None,
  }
  let float_flow1 = test_layout_flow(
    [test_layout_paragraph(1, "Body 1"), test_layout_paragraph(2, "Body 2")],
    revision=1,
    tables=[floating],
  )
  let _ = paginate(float_probe, float_flow1, profile, images)
  let float_flow2 = test_layout_flow(
    [
      test_layout_paragraph(1, "Body 1 edited"),
      test_layout_paragraph(2, "Body 2"),
    ],
    revision=2,
    tables=[floating],
  )
  let float_inc = paginate(float_probe, float_flow2, profile, images)
  let float_cold = paginate(test_layout_probe(), float_flow2, profile, images)
  assert_eq(float_inc.reusedPages, 0)
  assert_eq(float_inc.comparedBlocks, 0)
  assert_layout_parity(float_inc, float_cold)
}
