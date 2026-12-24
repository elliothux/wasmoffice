///|
const DiffCoordEpsilon : Double = 1.0e-4

///|
const DiffTextPreviewLimit : Int32 = 4096

///|
const DiffPageLimitMax : Int32 = 500

///|
#derive(Eq, ToJson, Debug)
pub(all) struct PptxDiffBudget {
  max_objects : Int32
  max_diffs : Int32
}

///|
pub extend PptxDiffBudget with Eq::{equal, not_equal}

///|
pub extend PptxDiffBudget with ToJson::{to_json}

///|
pub extend PptxDiffBudget with Debug::{to_repr}

///|
pub fn PptxDiffBudget::default() -> PptxDiffBudget {
  { max_objects: 5000, max_diffs: 2000, }
}

///|
pub fn PptxDiffBudget::new(
  max_objects~ : Int32 = 5000,
  max_diffs~ : Int32 = 2000,
) -> PptxDiffBudget raise @failure.Failure {
  guard max_objects >= 1 && max_objects <= 100_000 else {
    @failure.reject("invalid-limit", "maxObjects must be between 1 and 100000")
  }
  guard max_diffs >= 1 && max_diffs <= 50_000 else {
    @failure.reject("invalid-limit", "maxDiffs must be between 1 and 50000")
  }
  { max_objects, max_diffs, }
}

///|
#derive(ToJson, Debug)
pub(all) struct PptxDiffItem {
  id : String
  kind : String
  summary : String
  leftAnchor : Json?
  rightAnchor : Json?
  locatable : Bool
  recalcImpact : Bool
  details : Json?
}

///|
pub extend PptxDiffItem with ToJson::{to_json}

///|
pub extend PptxDiffItem with Debug::{to_repr}

///|
#derive(ToJson, Debug)
pub(all) struct PptxDiffPage {
  diffId : String
  total : Int32
  offset : Int32
  limit : Int32
  truncated : Bool
  unrefinedRanges : Array[Json]
  leftRevision : Int32
  rightRevision : Int32
  items : Array[PptxDiffItem]
}

///|
pub extend PptxDiffPage with ToJson::{to_json}

///|
pub extend PptxDiffPage with Debug::{to_repr}

///|
pub struct PptxDiffSession {
  items : Array[PptxDiffItem]
  truncated : Bool
  unrefined_ranges : Array[Json]
  left_revision : Int32
  right_revision : Int32
}

///|
pub fn PptxDiffSession::total(self : PptxDiffSession) -> Int32 {
  self.items.length()
}

///|
pub fn PptxDiffSession::is_truncated(self : PptxDiffSession) -> Bool {
  self.truncated
}

///|
pub fn PptxDiffSession::unrefined_ranges(self : PptxDiffSession) -> Array[Json] {
  self.unrefined_ranges.copy()
}

///|
pub fn PptxDiffSession::left_revision(self : PptxDiffSession) -> Int32 {
  self.left_revision
}

///|
pub fn PptxDiffSession::right_revision(self : PptxDiffSession) -> Int32 {
  self.right_revision
}

///|
pub fn PptxDiffSession::page(
  self : PptxDiffSession,
  offset : Int32,
  limit : Int32,
  diff_id~ : String = "",
) -> PptxDiffPage raise @failure.Failure {
  guard offset >= 0 else {
    @failure.reject("invalid-operation", "Diff offset must be non-negative")
  }
  guard limit >= 1 && limit <= DiffPageLimitMax else {
    @failure.reject(
      "invalid-operation",
      "Diff limit must be between 1 and \{DiffPageLimitMax}",
    )
  }
  let total = self.items.length()
  let start = offset.min(total)
  let end = (start.to_int64() + limit.to_int64()).min(total.to_int64()).to_int()
  {
    diffId: diff_id,
    total,
    offset: start,
    limit,
    truncated: self.truncated,
    unrefinedRanges: self.unrefined_ranges.copy(),
    leftRevision: self.left_revision,
    rightRevision: self.right_revision,
    items: self.items[start:end].to_owned(),
  }
}

///|
fn lex_compare_strings(a : String, b : String) -> Int32 {
  let min_len = a.length().min(b.length())
  for i in 0..<min_len {
    let ca = a[i].to_int()
    let cb = b[i].to_int()
    if ca != cb {
      return if ca < cb { -1 } else { 1 }
    }
  }
  if a.length() < b.length() {
    -1
  } else if a.length() > b.length() {
    1
  } else {
    0
  }
}

///|
fn diff_anchor(
  slide_part : String,
  slide_index : Int32,
  object_id : String,
) -> Json {
  {
    "slide": Json(slide_part),
    "slideIndex": Json(slide_index),
    "objectId": Json(object_id),
  }
}

///|
fn diff_truncated_text(value : String) -> (String, Bool) {
  if value.length() <= DiffTextPreviewLimit {
    return (value, false)
  }
  let mut cut = DiffTextPreviewLimit
  // Avoid splitting a UTF-16 surrogate pair at the truncation boundary.
  if cut > 0 &&
    cut < value.length() &&
    value[cut - 1].to_int() >= 0xd800 &&
    value[cut - 1].to_int() <= 0xdbff {
    cut -= 1
  }
  (value[:cut].to_owned(), true)
}

///|
fn diff_geo_json(geometry : Geometry?) -> Json {
  match geometry {
    None => Json::null()
    Some(g) =>
      {
        "x": Json(g.x),
        "y": Json(g.y),
        "width": Json(g.width),
        "height": Json(g.height),
        "rotation": Json(g.rotation),
        "flipX": Json(g.flip_x),
        "flipY": Json(g.flip_y),
      }
  }
}

///|
fn diff_geometry_changes(left : Geometry?, right : Geometry?) -> Array[String] {
  let changed : Array[String] = []
  match (left, right) {
    (None, None) => ()
    (Some(_), None) | (None, Some(_)) => changed.push("presence")
    (Some(a), Some(b)) => {
      if (a.x - b.x).abs() > DiffCoordEpsilon {
        changed.push("x")
      }
      if (a.y - b.y).abs() > DiffCoordEpsilon {
        changed.push("y")
      }
      if (a.width - b.width).abs() > DiffCoordEpsilon {
        changed.push("width")
      }
      if (a.height - b.height).abs() > DiffCoordEpsilon {
        changed.push("height")
      }
      if (a.rotation - b.rotation).abs() > DiffCoordEpsilon {
        changed.push("rotation")
      }
      if a.flip_x != b.flip_x {
        changed.push("flipX")
      }
      if a.flip_y != b.flip_y {
        changed.push("flipY")
      }
    }
  }
  changed
}

///|
fn object_diff_text(obj : Object) -> String {
  match obj.table {
    Some(table) => {
      let cells : Array[String] = []
      for r, row in table.rows {
        for c, cell in row.cells {
          if cell.owner() {
            cells.push("[\{r},\{c}]" + obj.table_cell(cell).accessible_text())
          }
        }
      }
      cells.join("\n")
    }
    None => obj.accessible_text()
  }
}

///|
fn object_text_style_json(obj : Object) -> Json {
  let runs : Array[Json] = []
  let collect = (paragraphs : Array[TextParagraph]) => {
    for p in paragraphs {
      for run in p.runs {
        if run.text.is_empty() && p.runs.length() > 1 {
          continue
        }
        let s = run.style()
        runs.push({
          "font": Json(s.font),
          "size": Json(s.size),
          "color": Json(s.color),
          "underline": Json(s.underline),
          "strike": Json(s.strike),
          "highlight": Json(s.highlight),
          "script": Json(s.script),
        })
      }
    }
  }
  match obj.table {
    Some(table) =>
      for row in table.rows {
        for cell in row.cells {
          if cell.owner() {
            collect(cell.paragraphs)
          }
        }
      }
    None => collect(obj.paragraphs)
  }
  Json::array(runs)
}

///|
fn object_style_fields(obj : Object) -> Map[String, Json] {
  let table_fill = obj.table.map(t => Json(t.fill)).unwrap_or(Json::null())
  let table_alpha = obj.table.map(t => Json(t.alpha)).unwrap_or(Json::null())
  {
    "fill": Json(obj.fill),
    "gradient": nullable_json(obj.gradient),
    "fillAlpha": Json(obj.fill_alpha),
    "stroke": Json(obj.stroke),
    "strokeAlpha": Json(obj.stroke_alpha),
    "lineWidth": Json(obj.line_width),
    "dash": Json(obj.dash.markup()),
    "cap": Json(obj.cap),
    "join": Json(obj.join),
    "miter": Json(obj.miter),
    "headEnd": ToJson::to_json(obj.ends.0),
    "tailEnd": ToJson::to_json(obj.ends.1),
    "preset": Json(obj.preset),
    "opacity": Json(obj.opacity),
    "hidden": Json(obj.hidden),
    "tableFill": table_fill,
    "tableAlpha": table_alpha,
    "textStyle": object_text_style_json(obj),
  }
}

///|
fn diff_style_changes(
  left : Object,
  right : Object,
) -> (Array[String], Json, Json) {
  let changed : Array[String] = []
  if left.fill != right.fill {
    changed.push("fill")
  }
  if left.gradient != right.gradient {
    changed.push("gradient")
  }
  if (left.fill_alpha - right.fill_alpha).abs() > DiffCoordEpsilon {
    changed.push("fillAlpha")
  }
  if left.stroke != right.stroke {
    changed.push("stroke")
  }
  if (left.stroke_alpha - right.stroke_alpha).abs() > DiffCoordEpsilon {
    changed.push("strokeAlpha")
  }
  if (left.line_width - right.line_width).abs() > DiffCoordEpsilon {
    changed.push("lineWidth")
  }
  if left.dash != right.dash {
    changed.push("dash")
  }
  if left.cap != right.cap {
    changed.push("cap")
  }
  if left.join != right.join {
    changed.push("join")
  }
  if (left.miter - right.miter).abs() > DiffCoordEpsilon {
    changed.push("miter")
  }
  if left.ends != right.ends {
    changed.push("lineEnds")
  }
  if left.preset != right.preset {
    changed.push("preset")
  }
  if (left.opacity - right.opacity).abs() > DiffCoordEpsilon {
    changed.push("opacity")
  }
  if left.hidden != right.hidden {
    changed.push("hidden")
  }
  let left_tf = left.table.map(t => (t.fill, t.alpha))
  let right_tf = right.table.map(t => (t.fill, t.alpha))
  match (left_tf, right_tf) {
    (Some((lf, la)), Some((rf, ra))) =>
      if lf != rf || (la - ra).abs() > DiffCoordEpsilon {
        changed.push("tableFill")
      }
    (None, None) => ()
    _ => changed.push("tableFill")
  }
  let left_ts = object_text_style_json(left)
  let right_ts = object_text_style_json(right)
  if left_ts != right_ts {
    changed.push("textStyle")
  }
  if changed.is_empty() {
    return (changed, Json::null(), Json::null())
  }
  (
    changed,
    Json::object(object_style_fields(left)),
    Json::object(object_style_fields(right)),
  )
}

///|
priv struct DiffSlideEntry {
  index_1based : Int32
  part : String
  slide_id : String
  slide : Slide
}

///|
/// Reads slide identities directly from `main` + `slides` order without
/// mutating any lazy snapshot cache on `session`.
fn read_diff_slides(session : Session) -> Array[DiffSlideEntry] {
  let root = session.main.root("presentation") catch {
    _ =>
      return session.slides.mapi((i, slide) => DiffSlideEntry::{
        index_1based: i + 1,
        part: slide.tree.part,
        slide_id: "",
        slide,
      })
  }
  let list = session.main.required(root.id, "sldIdLst", uri=presentation_uri) catch {
    _ =>
      return session.slides.mapi((i, slide) => DiffSlideEntry::{
        index_1based: i + 1,
        part: slide.tree.part,
        slide_id: "",
        slide,
      })
  }
  let nodes = session.main.all(list.id, "sldId", uri=presentation_uri)
  session.slides.mapi((i, slide) => {
    let slide_id = if i < nodes.length() &&
      nodes.length() == session.slides.length() {
      let raw = nodes[i].attribute("id").unwrap_or("")
      source_identity(raw) catch {
        _ => raw
      }
    } else {
      ""
    }
    DiffSlideEntry::{
      index_1based: i + 1,
      part: slide.tree.part,
      slide_id,
      slide,
    }
  })
}

///|
fn local_objects_by_id(slide : Slide) -> Map[String, Object] {
  let map : Map[String, Object] = Map([])
  for obj in slide.objects {
    if obj.source.tree.part != slide.tree.part {
      continue
    }
    let mut key = obj.id
    let mut dup = 1
    while map.contains(key) {
      key = "\{obj.id}#\{dup}"
      dup += 1
    }
    map[key] = obj
  }
  map
}

///|
priv struct DiffAccumulator {
  budget : PptxDiffBudget
  items : Array[PptxDiffItem]
  unrefined : Array[Json]
  mut objects_scanned : Int32
  mut next_id : Int32
  mut truncated : Bool
}

///|
fn DiffAccumulator::push_item(
  self : DiffAccumulator,
  kind : String,
  summary : String,
  left_anchor : Json?,
  right_anchor : Json?,
  details : Json?,
  overflow_range : Json,
) -> Bool {
  if self.items.length() >= self.budget.max_diffs {
    self.truncated = true
    self.unrefined.push(overflow_range)
    return false
  }
  let id = "diff-\{self.next_id}"
  self.next_id += 1
  self.items.push({
    id,
    kind,
    summary,
    leftAnchor: left_anchor,
    rightAnchor: right_anchor,
    locatable: left_anchor is Some(_) || right_anchor is Some(_),
    recalcImpact: false,
    details,
  })
  true
}

///|
fn DiffAccumulator::charge_object(
  self : DiffAccumulator,
  overflow_range : Json,
) -> Bool {
  if self.objects_scanned >= self.budget.max_objects {
    self.truncated = true
    self.unrefined.push(overflow_range)
    return false
  }
  self.objects_scanned += 1
  true
}

///|
fn pair_diff_slides(
  left_slides : Array[DiffSlideEntry],
  right_slides : Array[DiffSlideEntry],
  same_origin : Bool,
) -> (
  Array[(DiffSlideEntry, DiffSlideEntry)],
  Array[DiffSlideEntry],
  Array[DiffSlideEntry],
) {
  let matched : Array[(DiffSlideEntry, DiffSlideEntry)] = []
  let left_used = Array::make(left_slides.length(), false)
  let right_used = Array::make(right_slides.length(), false)
  if same_origin {
    // Pass 1: exact (sldId, part) match.
    let right_exact : Map[String, Array[Int32]] = Map([])
    for ri, rs in right_slides {
      let key = rs.slide_id + "\u{0}" + rs.part
      right_exact.get_or_init(key, () => []).push(ri)
    }
    for li, ls in left_slides {
      let key = ls.slide_id + "\u{0}" + ls.part
      if right_exact.get(key) is Some([ri]) && !right_used[ri] {
        matched.push((ls, right_slides[ri]))
        left_used[li] = true
        right_used[ri] = true
      }
    }
    // Pass 2: unique non-empty sldId match for renamed slide parts.
    let left_by_id : Map[String, Array[Int32]] = Map([])
    let right_by_id : Map[String, Array[Int32]] = Map([])
    for li, ls in left_slides {
      if !left_used[li] && !ls.slide_id.is_empty() {
        left_by_id.get_or_init(ls.slide_id, () => []).push(li)
      }
    }
    for ri, rs in right_slides {
      if !right_used[ri] && !rs.slide_id.is_empty() {
        right_by_id.get_or_init(rs.slide_id, () => []).push(ri)
      }
    }
    for sid, lis in left_by_id {
      if lis is [li] && right_by_id.get(sid) is Some([ri]) {
        if !left_used[li] && !right_used[ri] {
          matched.push((left_slides[li], right_slides[ri]))
          left_used[li] = true
          right_used[ri] = true
        }
      }
    }
  }
  let left_only : Array[DiffSlideEntry] = []
  let right_only : Array[DiffSlideEntry] = []
  for li, ls in left_slides {
    if !left_used[li] {
      left_only.push(ls)
    }
  }
  for ri, rs in right_slides {
    if !right_used[ri] {
      right_only.push(rs)
    }
  }
  (matched, left_only, right_only)
}

///|
fn object_snapshot_details(obj : Object) -> Json {
  let (preview, text_truncated) = diff_truncated_text(object_diff_text(obj))
  let fields : Map[String, Json] = {
    "objectKind": Json(obj.kind),
    "name": Json(obj.name),
    "text": Json(preview),
    "geometry": diff_geo_json(obj.geometry),
  }
  if text_truncated {
    fields["textTruncated"] = Json(true)
  }
  Json::object(fields)
}

///|
fn diff_matched_slide(
  acc : DiffAccumulator,
  left : DiffSlideEntry,
  right : DiffSlideEntry,
) -> Bool {
  let left_objs = local_objects_by_id(left.slide)
  let right_objs = local_objects_by_id(right.slide)
  let key_set : Set[String] = Set([])
  for k in left_objs.keys() {
    key_set.insert(k)
  }
  for k in right_objs.keys() {
    key_set.insert(k)
  }
  let keys = key_set.to_array()
  keys.sort_by(lex_compare_strings)
  for key in keys {
    let slide_range : Json = {
      "slide": Json(left.part),
      "slideIndex": Json(left.index_1based),
      "objectId": Json(key),
      "reason": Json("max-objects"),
    }
    if !acc.charge_object(slide_range) {
      return false
    }
    match (left_objs.get(key), right_objs.get(key)) {
      (Some(lo), None) => {
        let la = diff_anchor(left.part, left.index_1based, lo.id)
        let diff_range : Json = {
          "slide": Json(left.part),
          "slideIndex": Json(left.index_1based),
          "objectId": Json(lo.id),
          "reason": Json("max-diffs"),
        }
        if !acc.push_item(
            "delete",
            "Deleted object \{lo.id}",
            Some(la),
            None,
            Some(object_snapshot_details(lo)),
            diff_range,
          ) {
          return false
        }
      }
      (None, Some(ro)) => {
        let ra = diff_anchor(right.part, right.index_1based, ro.id)
        let diff_range : Json = {
          "slide": Json(right.part),
          "slideIndex": Json(right.index_1based),
          "objectId": Json(ro.id),
          "reason": Json("max-diffs"),
        }
        if !acc.push_item(
            "insert",
            "Inserted object \{ro.id}",
            None,
            Some(ra),
            Some(object_snapshot_details(ro)),
            diff_range,
          ) {
          return false
        }
      }
      (Some(lo), Some(ro)) => {
        let la = diff_anchor(left.part, left.index_1based, lo.id)
        let ra = diff_anchor(right.part, right.index_1based, ro.id)
        let diff_range : Json = {
          "slide": Json(left.part),
          "slideIndex": Json(left.index_1based),
          "objectId": Json(lo.id),
          "reason": Json("max-diffs"),
        }
        let lt = object_diff_text(lo)
        let rt = object_diff_text(ro)
        if lt != rt {
          let (before_s, before_trunc) = diff_truncated_text(lt)
          let (after_s, after_trunc) = diff_truncated_text(rt)
          let details : Map[String, Json] = {
            "before": Json(before_s),
            "after": Json(after_s),
          }
          if before_trunc || after_trunc {
            details["beforeLength"] = Json(lt.length())
            details["afterLength"] = Json(rt.length())
            details["truncated"] = Json(true)
          }
          if !acc.push_item(
              "text",
              "Text changed in object \{lo.id}",
              Some(la),
              Some(ra),
              Some(Json::object(details)),
              diff_range,
            ) {
            return false
          }
        }
        let geo_fields = diff_geometry_changes(lo.geometry, ro.geometry)
        if !geo_fields.is_empty() {
          let details : Json = {
            "before": diff_geo_json(lo.geometry),
            "after": diff_geo_json(ro.geometry),
            "changedFields": Json::array(geo_fields.map(f => Json(f))),
          }
          if !acc.push_item(
              "geometry",
              "Geometry changed in object \{lo.id}",
              Some(la),
              Some(ra),
              Some(details),
              diff_range,
            ) {
            return false
          }
        }
        let (style_fields, left_style, right_style) = diff_style_changes(lo, ro)
        if !style_fields.is_empty() {
          let details : Json = {
            "before": left_style,
            "after": right_style,
            "changedFields": Json::array(style_fields.map(f => Json(f))),
          }
          if !acc.push_item(
              "style",
              "Style changed in object \{lo.id}",
              Some(la),
              Some(ra),
              Some(details),
              diff_range,
            ) {
            return false
          }
        }
      }
      (None, None) => ()
    }
  }
  true
}

///|
/// Compares two live PPTX sessions without mutating either session.
pub fn compare_pptx_session(
  left : Session,
  right : Session,
  diff_budget~ : PptxDiffBudget = PptxDiffBudget::default(),
  same_origin~ : Bool = true,
) -> PptxDiffSession raise @failure.Failure {
  left.check()
  right.check()
  guard diff_budget.max_objects >= 1 && diff_budget.max_diffs >= 1 else {
    @failure.reject("invalid-limit", "Diff budgets must be positive")
  }
  let left_slides = read_diff_slides(left)
  let right_slides = read_diff_slides(right)
  let (matched, left_only, right_only) = pair_diff_slides(
    left_slides, right_slides, same_origin,
  )
  let acc : DiffAccumulator = {
    budget: diff_budget,
    items: [],
    unrefined: [],
    objects_scanned: 0,
    next_id: 1,
    truncated: false,
  }
  for entry in matched {
    if !diff_matched_slide(acc, entry.0, entry.1) {
      break
    }
  }
  if !acc.truncated {
    for ls in left_only {
      let range : Json = {
        "slide": Json(ls.part),
        "slideIndex": Json(ls.index_1based),
        "reason": Json("max-objects"),
      }
      if !acc.charge_object(range) {
        break
      }
      let diff_range : Json = {
        "slide": Json(ls.part),
        "slideIndex": Json(ls.index_1based),
        "reason": Json("max-diffs"),
      }
      let count = ls.slide.objects
        .filter(o => o.source.tree.part == ls.part)
        .length()
      if !acc.push_item(
          "slide-delete",
          "Deleted slide \{ls.index_1based}",
          Some(diff_anchor(ls.part, ls.index_1based, "")),
          None,
          Some({ "slideId": Json(ls.slide_id), "objectCount": Json(count) }),
          diff_range,
        ) {
        break
      }
    }
  }
  if !acc.truncated {
    for rs in right_only {
      let range : Json = {
        "slide": Json(rs.part),
        "slideIndex": Json(rs.index_1based),
        "reason": Json("max-objects"),
      }
      if !acc.charge_object(range) {
        break
      }
      let diff_range : Json = {
        "slide": Json(rs.part),
        "slideIndex": Json(rs.index_1based),
        "reason": Json("max-diffs"),
      }
      let count = rs.slide.objects
        .filter(o => o.source.tree.part == rs.part)
        .length()
      if !acc.push_item(
          "slide-insert",
          "Inserted slide \{rs.index_1based}",
          None,
          Some(diff_anchor(rs.part, rs.index_1based, "")),
          Some({ "slideId": Json(rs.slide_id), "objectCount": Json(count) }),
          diff_range,
        ) {
        break
      }
    }
  }
  {
    items: acc.items,
    truncated: acc.truncated,
    unrefined_ranges: acc.unrefined,
    left_revision: left.revision,
    right_revision: right.revision,
  }
}

///|
/// Opens `right_bytes` ephemerally and compares against `self` with zero writes
/// to `self`.
pub fn Session::compare_pptx(
  self : Session,
  right_bytes : Bytes,
  budget : @archive.Budget,
  diff_budget~ : PptxDiffBudget = PptxDiffBudget::default(),
  same_origin~ : Bool = true,
) -> PptxDiffSession raise @failure.Failure {
  self.check()
  let right = Session::open(right_bytes, budget)
  defer right.close()
  compare_pptx_session(self, right, diff_budget~, same_origin~)
}
