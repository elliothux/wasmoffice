///|
fn pgi_test_layout(
  pages : Array[PageFrame],
  running~ : Array[PageFrame] = [],
  fonts~ : Array[FontInfo] = [],
  revision~ : Int32 = 3,
) -> Layout raise @failure.Failure {
  let probe = TextProbe::new()
  let flow : Flow = {
    revision,
    sectionBreaks: [],
    endnotesAt: "docEnd",
    footnotesAt: "pageBottom",
    background: "ffffff",
    pageBorders: PageBorders::new(),
    page: { width: 612, height: 792, top: 72, right: 72, bottom: 72, left: 72, },
    pageNumbering: PageNumbering::new(),
    lineNumbering: None,
    bookmarks: Map([]),
    outlineLevels: Map([]),
    columns: Columns::new(),
    paragraphs: [],
    diagnostics: [],
    tables: [],
    headers: Map([]),
    headerDistance: 36,
    footers: Map([]),
    footerDistance: 36,
    notes: [],
    differentFirst: false,
    differentEven: false,
    additiveSpacing: false,
  }
  let base = paginate(probe, flow, Map([]), Images::new())
  let font_list = if fonts.is_empty() { [pgi_test_font()] } else { fonts }
  { ..base, pages, running, fonts: font_list, revision, }
}

///|
fn pgi_test_font() -> FontInfo {
  {
    identity: "test-sans",
    face: 0,
    variation: "",
    upem: 1000,
    sha256: "0000000000000000000000000000000000000000000000000000000000000000",
    ascent: 800,
    descent: 200,
    bbox: [0, -200, 1000, 800],
    capHeight: 700,
    italicAngle: 0,
  }
}

///|
fn pgi_test_page(
  lines~ : Array[Line] = [],
  cell_areas~ : Array[CellArea] = [],
  width~ : Double = 612,
  height~ : Double = 792,
) -> PageFrame {
  {
    width,
    height,
    lines,
    borders: [],
    fills: [],
    pageBorders: [],
    cellAreas: cell_areas,
  }
}

///|
fn pgi_test_glyph(cluster : Int32, x : Double, advance : Int32) -> Glyph {
  {
    id: (cluster + 1).reinterpret_as_uint(),
    cluster,
    font: 0,
    outline: "",
    strokeWidth: 0,
    x,
    y: 0,
    scale: 0.012,
    advance,
    yAdvance: 0,
    xOffset: 0,
    yOffset: 0,
  }
}

///|
fn pgi_test_run(
  start : Int32,
  text : String,
  glyphs : Array[Glyph],
  bidi : Array[GlyphRun],
  x : Double,
  baseline : Double,
) -> PlacedRun {
  {
    start,
    sources: [],
    color: "000000",
    size: 12,
    text,
    glyphs,
    bidi,
    x,
    baseline,
    nominalSize: 12,
    rise: 0,
    decorations: [],
  }
}

///|
fn pgi_test_line(
  paragraph : Int32,
  text : String,
  x : Double,
  y : Double,
  width : Double,
  height : Double,
  carets : Array[Caret],
  runs~ : Array[PlacedRun] = [],
  drawings~ : Array[PlacedDrawingFrame] = [],
  start~ : Int32 = 0,
  end? : Int32,
  base_level~ : Int32 = 0,
  container~ : Int32 = 0,
  caret_portions~ : Array[CaretPortion] = [],
  vertical? : Matrix,
  cell_clip? : Border,
  clip~ : Bool = false,
  read_only_reason~ : String = "",
) -> Line {
  {
    paragraph,
    container,
    baseLevel: base_level,
    text,
    start,
    end: end.unwrap_or(start + text.length()),
    caretOnly: false,
    repeated: false,
    x,
    areaX: x,
    areaWidth: width,
    y,
    width,
    height,
    clip,
    cellClip: cell_clip,
    justified: false,
    bars: [],
    marker: [],
    markerImage: None,
    markerText: "",
    lineNumber: None,
    runs,
    drawings,
    carets,
    caretPortions: caret_portions,
    vertical,
    readOnlyReason: read_only_reason,
  }
}

///|
fn pgi_test_anchor(
  behind~ : Bool = false,
  order~ : Int64 = 0L,
  angle~ : Double = 0,
) -> DrawingAnchor {
  let polygon : WrapPolygon? = if angle == 0 {
    None
  } else {
    Some({ points: [(0, 0), (1, 0), (1, 1), (0, 1)], angle, edited: false, })
  }
  {
    horizontal: Offset("page", 0),
    vertical: Offset("page", 0),
    behind,
    allowOverlap: true,
    order,
    wrapping: if polygon is Some(_) {
      "tight"
    } else {
      "none"
    },
    wrapSide: "bothSides",
    distance: { top: 0, right: 0, bottom: 0, left: 0, },
    polygon,
  }
}

///|
fn pgi_test_drawing(
  start : Int32,
  x : Double,
  y : Double,
  width : Double,
  height : Double,
  content : DrawingContent,
  anchor? : DrawingAnchor,
) -> PlacedDrawingFrame {
  {
    start,
    level: 0,
    x,
    y,
    width,
    height,
    effectExtent: (0, 0, 0, 0),
    anchor,
    content,
  }
}

///|
fn pgi_test_close(a : Double, b : Double) -> Bool {
  (a - b).abs() < 0.00001
}

///|
fn pgi_test_find_caret(
  carets : Array[GeometryCaret],
  offset : Int32,
  affinity : String,
  frame_start~ : Int32? = None,
) -> GeometryCaret? {
  carets
  .iter()
  .find_first(c => {
    c.offset == offset && c.affinity == affinity && c.frameStart == frame_start
  })
}

///|
fn pgi_test_assert_matches_hit(
  actual : GeometryCaret,
  expected : Hit,
  msg : String,
) -> Unit raise {
  assert_eq(actual.offset, expected.offset, msg=msg + ": offset")
  assert_eq(actual.affinity, expected.affinity, msg=msg + ": affinity")
  assert_eq(actual.frameStart, expected.frameStart, msg=msg + ": frameStart")
  assert_true(pgi_test_close(actual.x, expected.x), msg=msg + ": x")
  assert_true(pgi_test_close(actual.y, expected.y), msg=msg + ": y")
  assert_true(
    pgi_test_close(actual.height, expected.height),
    msg=msg + ": height",
  )
}

///|
test "PageGeometryIndex rejects out-of-bounds pages with invalid-page" {
  let layout = pgi_test_layout([pgi_test_page()])
  for bad_page in [-1, 1] {
    try layout.page_geometry_index(42, bad_page) catch {
      @failure.Failure(code="invalid-page", ..) => ()
      error => raise error
    } noraise {
      _ => fail("Expected invalid-page for page \{bad_page}")
    }
  }
}

///|
test "PageGeometryIndex carets match Layout::caret across LTR, BiDi, CJK, ligatures, vertical, and clipped cells" {
  // Paragraph 1: LTR "ab"
  let ltr_run = pgi_test_run(
    0,
    "ab",
    [pgi_test_glyph(0, 0, 500), pgi_test_glyph(1, 6, 500)],
    [{ start: 0, end: 2, level: 0, font: 0, script: "Latn", language: "en", }],
    72,
    81.6,
  )
  let ltr_line = pgi_test_line(
    1,
    "ab",
    72,
    72,
    12,
    14,
    [
      { offset: 0, before: 72, after: 72, },
      { offset: 1, before: 78, after: 78, },
      { offset: 2, before: 84, after: 84, },
    ],
    runs=[ltr_run],
  )
  // Paragraph 2: Mixed BiDi "aאb" (LTR=0, RTL=1, LTR=0)
  let bidi_run = pgi_test_run(
    0,
    "aאb",
    [
      pgi_test_glyph(0, 0, 500),
      pgi_test_glyph(1, 6, 500),
      pgi_test_glyph(2, 12, 500),
    ],
    [
      { start: 0, end: 1, level: 0, font: 0, script: "Latn", language: "en", },
      { start: 1, end: 2, level: 1, font: 0, script: "Hebr", language: "he", },
      { start: 2, end: 3, level: 0, font: 0, script: "Latn", language: "en", },
    ],
    72,
    105.6,
  )
  let bidi_line = pgi_test_line(
    2,
    "aאb",
    72,
    96,
    18,
    14,
    [
      { offset: 0, before: 72, after: 72, },
      { offset: 1, before: 78, after: 84, },
      { offset: 2, before: 78, after: 84, },
      { offset: 3, before: 90, after: 90, },
    ],
    runs=[bidi_run],
  )
  // Paragraph 3: CJK with explicit caretPortions height/y
  let cjk_run = pgi_test_run(
    0,
    "中文",
    [pgi_test_glyph(0, 0, 1000), pgi_test_glyph(1, 12, 1000)],
    [{ start: 0, end: 2, level: 0, font: 0, script: "Hani", language: "zh", }],
    72,
    132,
  )
  let cjk_line = pgi_test_line(
    3,
    "中文",
    72,
    120,
    24,
    18,
    [
      { offset: 0, before: 72, after: 72, },
      { offset: 1, before: 84, after: 84, },
      { offset: 2, before: 96, after: 96, },
    ],
    runs=[cjk_run],
    caret_portions=[{ start: 0, end: 2, y: 2, height: 12, }],
  )
  // Paragraph 4: Ligature "fi" represented as one cluster glyph with interior caret stop at offset 1
  let lig_run = pgi_test_run(
    0,
    "fi",
    [pgi_test_glyph(0, 0, 1000)],
    [{ start: 0, end: 2, level: 0, font: 0, script: "Latn", language: "en", }],
    72,
    159.6,
  )
  let lig_line = pgi_test_line(
    4,
    "fi",
    72,
    150,
    12,
    14,
    [
      { offset: 0, before: 72, after: 72, },
      { offset: 1, before: 78, after: 78, },
      { offset: 2, before: 84, after: 84, },
    ],
    runs=[lig_run],
  )
  // Paragraph 5: Vertical rotated line transform
  let vert_matrix = vertical_text_matrix(200, 180)
  let vert_run = pgi_test_run(
    0,
    "xy",
    [pgi_test_glyph(0, 0, 500), pgi_test_glyph(1, 6, 500)],
    [{ start: 0, end: 2, level: 0, font: 0, script: "Latn", language: "en", }],
    0,
    9.6,
  )
  let vert_line = pgi_test_line(
    5,
    "xy",
    0,
    0,
    12,
    14,
    [
      { offset: 0, before: 0, after: 0, },
      { offset: 1, before: 6, after: 6, },
      { offset: 2, before: 12, after: 12, },
    ],
    runs=[vert_run],
    vertical=vert_matrix,
  )
  // Paragraph 6: Clipped table cell line extending past cellClip
  let clip_rect : Border = { x: 72, y: 200, width: 20, height: 10, }
  let clip_run = pgi_test_run(
    0,
    "hi",
    [pgi_test_glyph(0, 0, 500), pgi_test_glyph(1, 6, 500)],
    [{ start: 0, end: 2, level: 0, font: 0, script: "Latn", language: "en", }],
    72,
    210,
  )
  let clip_line = pgi_test_line(
    6,
    "hi",
    72,
    198,
    12,
    18,
    [
      { offset: 0, before: 72, after: 72, },
      { offset: 1, before: 78, after: 78, },
      { offset: 2, before: 84, after: 84, },
    ],
    runs=[clip_run],
    cell_clip=clip_rect,
  )
  // Paragraph 7 spans page 0 -> page 1 to verify follow-frame caret metadata
  let p7_first = pgi_test_line(
    7,
    "ab",
    72,
    240,
    12,
    14,
    [
      { offset: 0, before: 72, after: 72, },
      { offset: 1, before: 78, after: 78, },
      { offset: 2, before: 84, after: 84, },
    ],
    start=0,
    end=2,
  )
  let p7_follow = pgi_test_line(
    7,
    "cd",
    72,
    72,
    12,
    14,
    [
      { offset: 2, before: 72, after: 72, },
      { offset: 3, before: 78, after: 78, },
      { offset: 4, before: 84, after: 84, },
    ],
    start=2,
    end=4,
  )
  let running_line = pgi_test_line(
    100,
    "Hd",
    72,
    36,
    12,
    14,
    [
      { offset: 0, before: 72, after: 72, },
      { offset: 1, before: 78, after: 78, },
      { offset: 2, before: 84, after: 84, },
    ],
    container=-1,
    read_only_reason="protected-content:running-area",
  )
  let layout = pgi_test_layout(
    [
      pgi_test_page(lines=[
        ltr_line, bidi_line, cjk_line, lig_line, vert_line, clip_line, p7_first,
      ]),
      pgi_test_page(lines=[p7_follow]),
    ],
    running=[pgi_test_page(lines=[running_line])],
    revision=9,
  )
  let idx0 = layout.page_geometry_index(123, 0)
  assert_eq(idx0.revision, 9)
  assert_eq(idx0.layoutId, 123)
  assert_eq(idx0.page, 0)
  assert_eq(idx0.lines.length(), 8)
  // Check LTR matches Layout::caret and Layout::hit_test
  for
    (offset, affinity) in [
      (0, "after"),
      (1, "before"),
      (1, "after"),
      (2, "before"),
    ] {
    let caret = pgi_test_find_caret(idx0.lines[0].carets, offset, affinity).unwrap()
    pgi_test_assert_matches_hit(
      caret,
      layout.caret(1, offset, affinity),
      "LTR(\{offset},\{affinity})",
    )
    assert_eq(caret.bidiLevel, Some(0))
  }
  let ltr_hit = layout.hit_test(0, 77, 79)
  let matched_hit = pgi_test_find_caret(
    idx0.lines[0].carets,
    ltr_hit.offset,
    ltr_hit.affinity,
  ).unwrap()
  pgi_test_assert_matches_hit(matched_hit, ltr_hit, "LTR hit_test")
  // Check BiDi stops keep differing before/after positions and levels
  let bidi_1_before = pgi_test_find_caret(idx0.lines[1].carets, 1, "before").unwrap()
  let bidi_1_after = pgi_test_find_caret(idx0.lines[1].carets, 1, "after").unwrap()
  assert_eq(bidi_1_before.bidiLevel, Some(0))
  assert_eq(bidi_1_after.bidiLevel, Some(1))
  assert_true(bidi_1_before.x != bidi_1_after.x)
  pgi_test_assert_matches_hit(
    bidi_1_before,
    layout.caret(2, 1, "before"),
    "BiDi(1,before)",
  )
  pgi_test_assert_matches_hit(
    bidi_1_after,
    layout.caret(2, 1, "after"),
    "BiDi(1,after)",
  )
  // Check CJK portion height/y
  let cjk_1 = pgi_test_find_caret(idx0.lines[2].carets, 1, "after").unwrap()
  assert_true(pgi_test_close(cjk_1.y, 122))
  assert_true(pgi_test_close(cjk_1.height, 12))
  pgi_test_assert_matches_hit(
    cjk_1,
    layout.caret(3, 1, "after"),
    "CJK(1,after)",
  )
  // Check ligature interior boundary stop
  let lig_1 = pgi_test_find_caret(idx0.lines[3].carets, 1, "after").unwrap()
  pgi_test_assert_matches_hit(lig_1, layout.caret(4, 1, "after"), "ligature(1)")
  // Check vertical line transform matrix and caret coordinates
  assert_eq(
    idx0.lines[4].vertical,
    Some([
      vert_matrix.a,
      vert_matrix.b,
      vert_matrix.c,
      vert_matrix.d,
      vert_matrix.e,
      vert_matrix.f,
    ]),
  )
  let vert_1 = pgi_test_find_caret(idx0.lines[4].carets, 1, "after").unwrap()
  pgi_test_assert_matches_hit(
    vert_1,
    layout.caret(5, 1, "after"),
    "vertical(1)",
  )
  // Check clipped table cell line
  assert_true(idx0.lines[5].cellClip is Some(_))
  let clip_1 = pgi_test_find_caret(idx0.lines[5].carets, 1, "after").unwrap()
  assert_true(pgi_test_close(clip_1.y, 200))
  assert_true(pgi_test_close(clip_1.height, 10))
  pgi_test_assert_matches_hit(clip_1, layout.caret(6, 1, "after"), "clipped(1)")
  // Check running line appended at end with readOnlyReason
  assert_eq(idx0.lines[7].paragraph, 100)
  assert_eq(idx0.lines[7].lineIndex, 0)
  assert_eq(idx0.lines[7].readOnlyReason, "protected-content:running-area")
  assert_eq(idx0.lines[7].carets.length(), 4)
  // Check page 1 follow-frame caret
  let idx1 = layout.page_geometry_index(123, 1)
  let follow = pgi_test_find_caret(
    idx1.lines[0].carets,
    1,
    "after",
    frame_start=Some(2),
  ).unwrap()
  pgi_test_assert_matches_hit(
    follow,
    layout.caret(7, 1, "after", frame_start=2),
    "follow-frame",
  )
  // JSON serialization smoke test
  assert_true(idx0.to_json() is Object(_))
}

///|
test "PageGeometryIndex object bounds, transforms, and zIndex match hit_test priority" {
  let shape : BasicShape = {
    preset: "rect",
    fill: "ff0000",
    stroke: "000000",
    lineWidth: 1,
    points: [],
    strokeAlpha: 1,
  }
  let tb_para : Paragraph = {
    id: 500,
    container: 0,
    nominalSize: 12,
    frame: None,
    spans: [
      {
        node: 1,
        text: "tb",
        style: TextStyle::new("Liberation Sans", 12, "000000"),
        drawing: None,
        field: "",
      },
    ],
    defaultTab: 36,
    tabs: [],
    decimalSymbol: ".",
    expandSoftBreak: false,
    before: 0,
    after: 0,
    line: Auto(1),
    lineGrid: None,
    eastAsian: None,
    left: 0,
    right: 0,
    first: 0,
    align: "left",
    rtl: false,
    marker: None,
    pageBreakBefore: false,
    keepLines: false,
    keepNext: false,
    widowControl: false,
    suppressLineNumbers: false,
    readOnlyReason: "",
  }
  let textbox = DrawingTextBox::new([tb_para], [4, 4, 4, 4], "t", true, true)
  let running_behind = pgi_test_drawing(
    0,
    100,
    100,
    60,
    60,
    Picture("r-behind", [0, 0, 0, 0]),
    anchor=pgi_test_anchor(behind=true, order=1L),
  )
  let running_front = pgi_test_drawing(
    1,
    100,
    100,
    60,
    60,
    Shape(shape),
    anchor=pgi_test_anchor(behind=false, order=2L),
  )
  let body_behind = pgi_test_drawing(
    2,
    100,
    100,
    60,
    60,
    Picture("b-behind", [0, 0, 0, 0]),
    anchor=pgi_test_anchor(behind=true, order=1L),
  )
  let body_inline_first = pgi_test_drawing(
    0,
    100,
    100,
    60,
    60,
    TextBox(shape, textbox),
  )
  let body_inline_second = pgi_test_drawing(
    1,
    100,
    100,
    60,
    60,
    Picture("b-inline-2", [0, 0, 0, 0]),
  )
  let body_front_low = pgi_test_drawing(
    3,
    100,
    100,
    60,
    60,
    Picture("b-front-low", [0, 0, 0, 0]),
    anchor=pgi_test_anchor(behind=false, order=5L),
  )
  let body_front_high = pgi_test_drawing(
    4,
    100,
    100,
    60,
    60,
    Picture("b-front-high", [0, 0, 0, 0]),
    anchor=pgi_test_anchor(behind=false, order=10L, angle=45),
  )
  let running_line = pgi_test_line(
    90,
    "",
    72,
    36,
    200,
    14,
    [],
    drawings=[running_behind, running_front],
    container=-1,
    read_only_reason="protected-content:running-area",
  )
  let line0 = pgi_test_line(10, "", 72, 100, 200, 60, [], drawings=[
    body_inline_first, body_behind,
  ])
  let line1 = pgi_test_line(11, "", 72, 100, 200, 60, [], drawings=[
    body_inline_second, body_front_high, body_front_low,
  ])
  let layout = pgi_test_layout([pgi_test_page(lines=[line0, line1])], running=[
    pgi_test_page(lines=[running_line]),
  ])
  let index = layout.page_geometry_index(1, 0)
  // Ascending zIndex:
  // 0: running behind (readOnly)
  // 1: running front (readOnly)
  // 2: body behind
  // 3: body inline second (lower priority than first in hit_test)
  // 4: body inline first (TextBox)
  // 5: body front low (order=5)
  // 6: body front high (order=10, rotated 45deg)
  assert_eq(index.objects.length(), 7)
  for i, obj in index.objects {
    assert_eq(obj.zIndex, i)
  }
  assert_eq(index.objects[0].id, "running:90:0:0")
  assert_eq(index.objects[0].readOnly, true)
  assert_eq(index.objects[1].id, "running:90:0:1")
  assert_eq(index.objects[1].readOnly, true)
  assert_eq(index.objects[1].kind, "shape")
  assert_eq(index.objects[2].id, "body:10:0:2")
  assert_eq(index.objects[2].readOnly, false)
  assert_eq(index.objects[3].id, "body:11:1:1")
  assert_eq(index.objects[4].id, "body:10:0:0")
  assert_eq(index.objects[4].kind, "textBox")
  assert_eq(index.objects[5].id, "body:11:1:3")
  assert_eq(index.objects[6].id, "body:11:1:4")
  let rot = centered_rotation(45, 130, 130)
  assert_true(pgi_test_close(index.objects[6].transform[0], rot.a))
  assert_true(pgi_test_close(index.objects[6].transform[1], rot.b))
  assert_true(pgi_test_close(index.objects[6].transform[4], rot.e))
  assert_true(pgi_test_close(index.objects[6].transform[5], rot.f))
  // Verify hit_test at overlapping center picks the highest-zIndex floating drawing
  let hit = layout.hit_test(0, 130, 130)
  assert_eq(hit.paragraph, 11)
  assert_eq(hit.drawingStart, Some(4))
}

///|
test "PageGeometryIndex infers tables, merged cells, disconnected tables, and nested tables" {
  let areas : Array[CellArea] = [
    // Table 0 at y=72: 3x3 with (0,0) colSpan=2 and (1,0) rowSpan=2
    { x: 72, y: 72, width: 200, height: 20, paragraphs: [1], },
    { x: 272, y: 72, width: 100, height: 20, paragraphs: [2], },
    { x: 72, y: 92, width: 100, height: 40, paragraphs: [3], },
    { x: 172, y: 92, width: 100, height: 20, paragraphs: [4], },
    { x: 272, y: 92, width: 100, height: 20, paragraphs: [5], },
    { x: 172, y: 112, width: 100, height: 20, paragraphs: [6], },
    { x: 272, y: 112, width: 100, height: 20, paragraphs: [7], },
    // Degenerate zero-width area must be ignored cleanly
    { x: 72, y: 150, width: 0, height: 20, paragraphs: [8], },
    // Table 1 at y=200: outer 1x1 cell containing nested 1x2 table
    { x: 72, y: 200, width: 200, height: 80, paragraphs: [9], },
    { x: 82, y: 210, width: 90, height: 30, paragraphs: [10], },
    { x: 172, y: 210, width: 90, height: 30, paragraphs: [11], },
  ]
  let layout = pgi_test_layout([pgi_test_page(cell_areas=areas)])
  let index = layout.page_geometry_index(7, 0)
  assert_eq(index.tables.length(), 3)
  let t0 = index.tables[0]
  assert_eq(t0.id, "table:0:0")
  assert_eq(t0.x, 72)
  assert_eq(t0.y, 72)
  assert_eq(t0.width, 300)
  assert_eq(t0.height, 60)
  assert_eq(t0.colBounds, [72, 172, 272, 372])
  assert_eq(t0.rowBounds, [72, 92, 112, 132])
  assert_eq(t0.mergedCells.length(), 2)
  assert_eq(t0.mergedCells[0].row, 0)
  assert_eq(t0.mergedCells[0].col, 0)
  assert_eq(t0.mergedCells[0].rowSpan, 1)
  assert_eq(t0.mergedCells[0].colSpan, 2)
  assert_eq(t0.mergedCells[1].row, 1)
  assert_eq(t0.mergedCells[1].col, 0)
  assert_eq(t0.mergedCells[1].rowSpan, 2)
  assert_eq(t0.mergedCells[1].colSpan, 1)
  let outer = index.tables[1]
  assert_eq(outer.id, "table:0:1")
  assert_eq(outer.mergedCells.length(), 0)
  assert_eq(outer.width, 200)
  let inner = index.tables[2]
  assert_eq(inner.id, "table:0:2")
  assert_eq(inner.colBounds, [82, 172, 262])
  assert_eq(inner.rowBounds, [210, 240])
  assert_eq(inner.mergedCells.length(), 0)
}

///|
test "PageGeometryIndex rejects pages exceeding caret budget" {
  let carets : Array[Caret] = []
  for i in 0..<40000 {
    let x = i.to_double()
    carets.push({ offset: i, before: x, after: x, })
  }
  let line = pgi_test_line(1, "", 0, 0, 40000, 14, carets)
  let layout = pgi_test_layout([pgi_test_page(lines=[line])])
  try layout.page_geometry_index(1, 0) catch {
    @failure.Failure(code="limit-exceeded", ..) => ()
    error => raise error
  } noraise {
    _ => fail("Expected limit-exceeded for oversized caret budget")
  }
}
