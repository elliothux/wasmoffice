///|
priv struct PagePosition {
  page : Int32
  lines : Int32
  borders : Int32
  fills : Int32
  cellAreas : Int32
  count : Int32
  y : Double
  after : Double
  gap : Double
  table : Int32?
  tableWidths : Array[Double]
  anchors : Int32
}

///|
priv struct TailPositionShift {
  base : Array[PagePosition]
  start : Int32
  old_start : Int32
  old_anchor : PagePosition
  new_anchor : PagePosition
  page_delta : Int32
}

///|
fn TailPositionShift::has_inline_deltas(self : TailPositionShift) -> Bool {
  self.new_anchor.lines != self.old_anchor.lines ||
  self.new_anchor.borders != self.old_anchor.borders ||
  self.new_anchor.fills != self.old_anchor.fills ||
  self.new_anchor.cellAreas != self.old_anchor.cellAreas
}

///|
struct PaginationCache {
  units : Int32
  context : String
  keys : Array[String]
  positions : Array[PagePosition]
  pages : Array[PageFrame]
  geometry : Array[PageGeometryCost]
  outlines : Map[String, (String, Int32)]
  outline_units : Int32
  anchors : Array[AnchorPlacement]
  blockIndex : BlockIndex?
  tail_shift : TailPositionShift?
}

///|
fn PaginationCache::position_count(self : PaginationCache) -> Int32 {
  match self.tail_shift {
    Some(shift) => shift.start + (shift.base.length() - shift.old_start)
    None => self.positions.length()
  }
}

///|
fn PaginationCache::position_at(
  self : PaginationCache,
  index : Int32,
) -> (PagePosition, Int32) {
  match self.tail_shift {
    Some(shift) if index >= shift.start =>
      (
        translated_position(
          shift.base[shift.old_start + (index - shift.start)],
          shift.old_anchor,
          shift.new_anchor,
        ),
        1,
      )
    _ => (self.positions[index], 0)
  }
}

///|
fn PaginationCache::last_position(
  self : PaginationCache,
) -> (PagePosition, Int32) {
  match self.tail_shift {
    Some(shift) if shift.old_start < shift.base.length() =>
      (
        translated_position(
          shift.base.last().unwrap(),
          shift.old_anchor,
          shift.new_anchor,
        ),
        1,
      )
    _ => (self.positions.last().unwrap(), 0)
  }
}

///|
fn PaginationCache::retain_position(
  self : PaginationCache,
  index : Int32,
  extra_page_delta : Int32,
) -> PagePosition {
  match self.tail_shift {
    Some(shift) if index >= shift.start => {
      let base = shift.base[shift.old_start + (index - shift.start)]
      let tree_delta = self.blockIndex
        .map(idx => idx.delta_at(index - 1).0)
        .unwrap_or(shift.page_delta)
      let page_delta = tree_delta + extra_page_delta
      if page_delta == 0 {
        base
      } else {
        { ..base, page: base.page + page_delta, }
      }
    }
    _ => {
      let pos = self.positions[index]
      if extra_page_delta == 0 {
        pos
      } else {
        { ..pos, page: pos.page + extra_page_delta, }
      }
    }
  }
}

///|
fn PaginationCache::materialize_positions(
  self : PaginationCache,
) -> (Array[PagePosition], Int32) {
  match self.tail_shift {
    None => (self.positions, 0)
    Some(shift) => {
      let count = shift.base.length() - shift.old_start
      let out : Array[PagePosition] = Array(capacity=shift.start + count)
      out.append(self.positions[0:shift.start].to_owned())
      if !shift.has_inline_deltas() && self.blockIndex is Some(idx) {
        out.append(shift.base[shift.old_start:].to_owned())
        idx.materialize_tail(shift.start - 1, shift.base, shift.old_start, out)
      } else {
        for offset in 0..<count {
          let base_pos = shift.base[shift.old_start + offset]
          out.push(
            translated_position(base_pos, shift.old_anchor, shift.new_anchor),
          )
        }
      }
      (out, count)
    }
  }
}

///|
fn build_tail_shift(
  old : PaginationCache,
  old_pos_index : Int32,
  new_start : Int32,
  before : PagePosition,
  now : PagePosition,
) -> (TailPositionShift?, Int32) {
  if old_pos_index + 1 >= old.position_count() {
    return (None, 0)
  }
  match old.tail_shift {
    None =>
      (
        Some({
          base: old.positions,
          start: new_start,
          old_start: old_pos_index + 1,
          old_anchor: before,
          new_anchor: now,
          page_delta: now.page - before.page,
        }),
        0,
      )
    Some(shift) if old_pos_index + 1 >= shift.start => {
      let base_before = if old_pos_index == shift.start - 1 {
        shift.old_anchor
      } else {
        shift.base[shift.old_start + (old_pos_index - shift.start)]
      }
      let new_old_start = shift.old_start + (old_pos_index + 1 - shift.start)
      (
        Some({
          base: shift.base,
          start: new_start,
          old_start: new_old_start,
          old_anchor: base_before,
          new_anchor: now,
          page_delta: now.page - base_before.page,
        }),
        0,
      )
    }
    Some(_) => {
      let (old_all, materialized) = old.materialize_positions()
      (
        Some({
          base: old_all,
          start: new_start,
          old_start: old_pos_index + 1,
          old_anchor: before,
          new_anchor: now,
          page_delta: now.page - before.page,
        }),
        materialized,
      )
    }
  }
}

///|
priv struct PageGeometryCost {
  units : Int32
  outlines : Array[String]
}

///|
priv struct PaginationReuse {
  old : PaginationCache
  prefix : Int32
  tail : (Int32, Int32)?
}

///|
fn Pagination::position(self : Pagination) -> PagePosition {
  let page = self.pages.last().unwrap()
  {
    page: self.pages.length() - 1,
    lines: page.lines.length(),
    borders: page.borders.length(),
    fills: page.fills.length(),
    cellAreas: page.cellAreas.length(),
    count: self.count,
    y: self.y,
    after: self.after,
    gap: self.gap,
    table: self.active_table,
    anchors: self.anchorPlacements.length(),
    tableWidths: self.active_table
    .bind(id => self.tables.get(id))
    .map(table => table.widths)
    .unwrap_or([]),
  }
}

///|
fn PagePosition::stable(self : PagePosition, other : PagePosition) -> Bool {
  self.table == other.table &&
  self.tableWidths == other.tableWidths &&
  self.y == other.y &&
  self.after == other.after &&
  self.gap == other.gap &&
  (self.lines == 0) == (other.lines == 0) &&
  (self.borders == 0) == (other.borders == 0) &&
  (self.cellAreas == 0) == (other.cellAreas == 0)
}

///|
fn Pagination::restore(
  self : Pagination,
  old : PaginationCache,
  position : PagePosition,
  images : Images,
  share_geometry : Bool,
  share_frames : Bool,
) -> Unit raise @failure.Failure {
  self.pages.clear()
  for index in 0..<position.page {
    let page = old.pages[index]
    let page = if share_frames {
      page
    } else {
      page.copy_geometry(share_geometry~)
    }
    page.validate_images(images)
    self.pages.push(page)
  }
  let page = old.pages[position.page]
  let prefix : PageFrame = {
    ..page,
    lines: page.lines[0:position.lines]
    .to_owned()
    .map(line => line.copy_geometry()),
    borders: page.borders[0:position.borders].to_owned(),
    fills: page.fills[0:position.fills].to_owned(),
    cellAreas: page.cellAreas[0:position.cellAreas]
    .to_owned()
    .map(area => area.copy_geometry()),
  }
  prefix.validate_images(images)
  self.pages.push(prefix)
  self.placedWrapping.clear()
  for frame in self.pages {
    for line in frame.lines {
      for image in line.drawings {
        if image.anchor is Some(anchor) && anchor.wrapping != "none" {
          self.placedWrapping[(line.paragraph, image.start)] = ()
        }
      }
    }
  }
  self.page = self.page_at(position.page)
  for placement in old.anchors[:position.anchors] {
    self.restore_anchor(placement)
  }
  self.y = position.y
  self.after = position.after
  self.gap = position.gap
  self.count = position.count
  self.active_table = position.table
}

///|
fn Pagination::append_tail(
  self : Pagination,
  old : PaginationCache,
  position : PagePosition,
  images : Images,
  share_geometry : Bool,
  share_frames : Bool,
) -> Unit raise @failure.Failure {
  let (end, end_translated) = old.last_position()
  self.translatedPositions += end_translated
  let count = self.count + end.count - position.count
  guard count <= 32768 &&
    self.pages.length() + old.pages.length() - position.page - 1 <=
    1024 * self.columns.count else {
    @failure.reject(
      "limit-exceeded", "Reused layout exceeds page or line budget",
    )
  }
  let page = old.pages[position.page]
  let tail : PageFrame = {
    ..page,
    lines: page.lines[position.lines:]
    .to_owned()
    .map(line => line.copy_geometry()),
    borders: page.borders[position.borders:].to_owned(),
    fills: page.fills[position.fills:].to_owned(),
    cellAreas: page.cellAreas[position.cellAreas:]
    .to_owned()
    .map(area => area.copy_geometry()),
  }
  tail.validate_images(images)
  let current = self.pages.last().unwrap()
  current.lines.append(tail.lines)
  current.borders.append(tail.borders)
  current.fills.append(tail.fills)
  current.cellAreas.append(tail.cellAreas)
  for index in (position.page + 1)..<old.pages.length() {
    let page = old.pages[index]
    let page = if share_frames && index < old.pages.length() - 1 {
      page
    } else {
      page.copy_geometry(share_geometry~)
    }
    page.validate_images(images)
    self.pages.push(page)
  }
  self.page = self.page_at(self.pages.length() - 1)
  self.y = end.y
  self.after = end.after
  self.gap = end.gap
  self.count = count
  self.active_table = end.table
  for index in position.anchors..<old.anchors.length() {
    self.restore_anchor(old.anchors[index])
  }
}

///|
fn PageGeometryCost::new(page : PageFrame) -> PageGeometryCost {
  let outlines = Map([])
  let mut units = paragraph_cache_units(
      0,
      page.lines,
      outlines=Some(outlines),
      count_outlines=false,
    ) +
    page.borders.length() * 6
  for stroke in page.borders {
    if stroke.diagonal is Some((_, dash, _)) {
      units += 5 + dash.length()
    }
  }
  for fill in page.fills {
    units += 4 + fill.color.length()
  }
  for area in page.cellAreas {
    units += 4 + area.paragraphs.length()
  }
  { units, outlines: outlines.keys().to_array(), }
}

///|
fn PaginationReuse::retained(
  self : PaginationReuse,
  index : Int32,
) -> (PageFrame, PageGeometryCost)? {
  let old_index = if index < self.prefix {
    index
  } else if self.tail is Some((current, old)) && index >= current {
    index - current + old
  } else {
    return None
  }
  Some((self.old.pages[old_index], self.old.geometry[old_index]))
}

///|
fn PageGeometryCost::update_outlines(
  self : PageGeometryCost,
  outlines : Map[String, (String, Int32)],
  delta : Int32,
) -> Int32 {
  let mut units = 0
  for outline in self.outlines {
    if outlines.get(outline) is Some((source, count)) {
      if count + delta == 0 {
        outlines.remove(outline)
        units -= outline.length()
      } else {
        outlines[outline] = (source, count + delta)
      }
    } else {
      outlines[outline] = (outline, delta)
      units += outline.length()
    }
  }
  units
}

///|
fn PaginationCache::capture(
  context : String,
  keys : Array[String],
  positions : Array[PagePosition],
  pages : Array[PageFrame],
  anchors : Array[AnchorPlacement],
  reuse : PaginationReuse?,
  share_geometry : Bool,
  block_index : BlockIndex?,
  tail_shift : TailPositionShift?,
) -> PaginationCache? {
  let mut units = context.length() +
    positions.length() * 11 +
    pages.length() * 2 +
    anchors.length() * 16 +
    block_index.map(idx => idx.units()).unwrap_or(0)
  for anchor in anchors {
    if anchor.wrap is Some(rect) {
      units += rect.contour.length() * 2
    }
    if anchor.overflow is Some(line) {
      units += paragraph_cache_units(0, [line])
    }
  }
  for position in positions {
    units += position.tableWidths.length()
  }
  if tail_shift is Some(shift) {
    units += 16 + shift.base.length() * 11
    for position in shift.base {
      units += position.tableWidths.length()
    }
  }
  for key in keys {
    units += key.length()
  }
  if units > 1048576 {
    return None
  }
  let (outlines, retained_outline_units) = if reuse is Some(prior) {
    let old = prior.old
    let outlines = old.outlines.copy()
    let mut outline_units = old.outline_units
    let end = prior.tail.map(pair => pair.1).unwrap_or(old.pages.length())
    for index in prior.prefix..<end {
      outline_units += old.geometry[index].update_outlines(outlines, -1)
    }
    (outlines, outline_units)
  } else {
    (Map([]), 0)
  }
  let mut outline_units = retained_outline_units
  let frames = []
  let geometry = []
  for index, page in pages {
    let prior = reuse.bind(item => item.retained(index))
    let cost = prior
      .map(pair => pair.1)
      .unwrap_or_else(() => PageGeometryCost::new(page))
    if prior is None {
      outline_units += cost.update_outlines(outlines, 1)
    }
    units += cost.units
    if units > 1048576 - outline_units {
      return None
    }
    frames.push(
      prior
      .map(pair => pair.0)
      .unwrap_or_else(() => {
        page.copy_geometry(outlines=Some(outlines), share_geometry~)
      }),
    )
    geometry.push(cost)
  }
  Some({
    units: units + outline_units,
    context,
    keys,
    positions,
    pages: frames,
    geometry,
    outlines,
    outline_units,
    anchors: anchors.copy(),
    blockIndex: block_index,
    tail_shift,
  })
}

///|
fn translated_position(
  position : PagePosition,
  old : PagePosition,
  current : PagePosition,
) -> PagePosition {
  let same_page = position.page == old.page
  if current.page == old.page &&
    current.count == old.count &&
    (
      !same_page ||
      (
        current.lines == old.lines &&
        current.borders == old.borders &&
        current.fills == old.fills &&
        current.cellAreas == old.cellAreas
      )
    ) {
    return position
  }
  {
    ..position,
    page: position.page + current.page - old.page,
    count: position.count + current.count - old.count,
    lines: position.lines +
    (if same_page { current.lines - old.lines } else { 0 }),
    borders: position.borders +
    (if same_page { current.borders - old.borders } else { 0 }),
    fills: position.fills +
    (if same_page { current.fills - old.fills } else { 0 }),
    cellAreas: position.cellAreas +
    (if same_page { current.cellAreas - old.cellAreas } else { 0 }),
  }
}
