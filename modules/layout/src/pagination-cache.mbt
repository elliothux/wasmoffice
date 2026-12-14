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
  let end = old.positions.last().unwrap()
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
) -> PaginationCache? {
  let mut units = context.length() +
    positions.length() * 11 +
    pages.length() * 2 +
    anchors.length() * 16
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
