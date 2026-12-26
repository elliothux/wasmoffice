///|
#derive(ToJson)
priv struct SplitPane {
  xSplit : Double
  ySplit : Double
  topLeftCell : String
  activePane : String
  primaryCell : String
}

///|
fn valid_split_length(value : Double) -> Bool {
  value >= 0 && value <= 20000000000.0
}

///|
fn split_pane_names(x : Double, y : Double) -> Array[String] {
  [
    "topLeft",
    ..if x > 0 {
      ["topRight"]
    } else {
      []
    },
    ..if y > 0 {
      ["bottomLeft"]
    } else {
      []
    },
    ..if x > 0 && y > 0 {
      ["bottomRight"]
    } else {
      []
    },
  ]
}

///|
fn read_split(
  view : @xml.Node,
  pane : @xml.Node,
) -> SplitPane raise @failure.Failure {
  let x = number(pane.attribute("xSplit").unwrap_or("0"))
  let y = number(pane.attribute("ySplit").unwrap_or("0"))
  let active = pane.attribute("activePane").unwrap_or("topLeft")
  guard valid_split_length(x) &&
    valid_split_length(y) &&
    split_pane_names(x, y).contains(active) else {
    @failure.reject("malformed-xlsx", "Invalid worksheet split pane")
  }
  {
    xSplit: x,
    ySplit: y,
    topLeftCell: Address::parse(pane.attribute("topLeftCell").unwrap_or("A1")).name(),
    activePane: active,
    primaryCell: Address::parse(view.attribute("topLeftCell").unwrap_or("A1")).name(),
  }
}

///|
fn Frozen::split(self : Frozen) -> SplitPane? {
  match self.view {
    Split(pane) => Some(pane)
    _ => None
  }
}

///|
#derive(Eq, ToJson)
priv struct SplitViewport {
  x : Double
  y : Double
  rightScroll : Double
  bottomScroll : Double
  activePane : String
}

///|
fn split_axis_size(twips : Double, viewport : Double) -> Double {
  if twips <= 0 || viewport < 32 {
    0
  } else {
    (twips / 20).clamp(min=16, max=viewport - 16)
  }
}

///|
fn SplitPane::viewport(
  self : SplitPane,
  dimensions : Dimensions,
  width : Double,
  height : Double,
  extent_x : Double,
  extent_y : Double,
  scroll : (Double, Double, String)?,
) -> SplitViewport raise @failure.Failure {
  let origin = Address::parse(self.topLeftCell)
  let (right, bottom, active) = scroll.unwrap_or(
    (
      dimensions.columns.position(origin.column),
      dimensions.rows.position(origin.row),
      self.activePane,
    ),
  )
  guard right >= 0 &&
    right <= 1000000000 &&
    bottom >= 0 &&
    bottom <= 1000000000 &&
    split_pane_names(self.xSplit, self.ySplit).contains(active) else {
    @failure.reject(
      "invalid-viewport", "Invalid split scroll position or active pane",
    )
  }
  let x = split_axis_size(self.xSplit, width)
  let y = split_axis_size(self.ySplit, height)
  {
    x,
    y,
    rightScroll: right.min((extent_x - width + x).max(0)),
    bottomScroll: bottom.min((extent_y - height + y).max(0)),
    activePane: active,
  }
}

///|
fn Axis::split_bands(
  self : Axis,
  primary : Double,
  secondary : Double,
  size : Double,
  viewport : Double,
  extent : Int32,
) -> Array[GridBand] raise @failure.Failure {
  if size == 0 {
    return self.bands(0, primary, viewport, extent)
  }
  let tail = viewport - size
  [
    {
      indices: self.visible(
        self.locate(primary),
        self.locate(primary + size).min(extent),
      ),
      scroll: primary,
      start: 0,
      size,
      frozen: false,
    },
    {
      indices: self.visible(
        self.locate(secondary),
        self.locate(secondary + tail).min(extent),
      ),
      scroll: secondary - size,
      start: size,
      size: tail,
      frozen: false,
    },
  ]
}

///|
fn Axis::reveal_split(
  self : Axis,
  focus : Int32,
  scroll : Double,
  size : Double,
) -> Double {
  let first = self.position(focus)
  let width = self.size(focus)
  if first < scroll || width > size {
    first
  } else {
    scroll.max(first + width - size)
  }
}

///|
fn SplitViewport::reveal(
  self : SplitViewport,
  dimensions : Dimensions,
  focus : Address,
  width : Double,
  height : Double,
  x : Double,
  y : Double,
) -> (SplitViewport, Double, Double) {
  let right = self.x > 0 && self.activePane.has_suffix("Right")
  let bottom = self.y > 0 && self.activePane.has_prefix("bottom")
  let px = dimensions.columns.reveal_split(
    focus.column,
    if right {
      self.rightScroll
    } else {
      x
    },
    if right {
      width - self.x
    } else if self.x > 0 {
      self.x
    } else {
      width
    },
  )
  let py = dimensions.rows.reveal_split(
    focus.row,
    if bottom {
      self.bottomScroll
    } else {
      y
    },
    if bottom {
      height - self.y
    } else if self.y > 0 {
      self.y
    } else {
      height
    },
  )
  (
    {
      ..self,
      rightScroll: if right {
        px
      } else {
        self.rightScroll
      },
      bottomScroll: if bottom {
        py
      } else {
        self.bottomScroll
      },
    },
    if right {
      x
    } else {
      px
    },
    if bottom {
      y
    } else {
      py
    },
  )
}

///|
fn Session::split_view(
  self : Session,
  sheet : String,
  x : Double,
  y : Double,
  origin : String?,
  active : String?,
) -> Json raise @failure.Failure {
  guard valid_split_length(x) && valid_split_length(y) else {
    @failure.reject("invalid-operation", "Invalid worksheet split lengths")
  }
  let index = self.sheet_index(sheet)
  let current = self.sheets[index]
  let reason = self.freeze_reason(current, require_calculation=false)
  guard reason.is_empty() else { @failure.reject("protected-content", reason) }
  let old = current.frozen.split()
  let removing = x == 0 && y == 0
  if removing && old is None {
    return self.query()
  }
  let panes = split_pane_names(x, y)
  let pane = active.unwrap_or_else(() => {
    old
    .map(split => split.activePane)
    .filter(pane => panes.contains(pane))
    .unwrap_or(panes.last().unwrap())
  })
  guard panes.contains(pane) else {
    @failure.reject(
      "invalid-operation", "Active pane must exist in the split view",
    )
  }
  let start = Address::parse(
    origin.unwrap_or_else(() => {
      old
      .map(split => split.topLeftCell)
      .unwrap_or_else(() => self.focus.name())
    }),
  ).name()
  if old is Some(old) &&
    old.xSplit == x &&
    old.ySplit == y &&
    old.topLeftCell == start &&
    old.activePane == pane {
    return self.query()
  }
  let tree = Tree::new(current.document)
  let previous = primary_view(tree)
  let selections = previous
    .map(view => tree.all(view.id, "selection"))
    .unwrap_or([])
  let markup = StringBuilder()
  if !removing {
    markup <+
      "<od:pane xmlns:od=\"\{spreadsheet_uri}\" state=\"split\" xSplit=\"\{x}\" ySplit=\"\{y}\" topLeftCell=\"\{start}\" activePane=\"\{pane}\"/>"
  }
  for position in panes {
    if position == pane && self.selection.0 == sheet {
      let areas = self.selected_areas()
      let ranges = escaped_attribute(areas.map(Range::name).join(" "))
      let id = if areas.length() > 1 {
        " activeCellId=\"\{areas.length() - 1}\""
      } else {
        ""
      }
      markup <+
        "<od:selection xmlns:od=\"\{spreadsheet_uri}\" pane=\"\{position}\" activeCell=\"\{self.focus.name()}\"\{id} sqref=\"\{ranges}\"/>"
    } else if selections
      .iter()
      .find_first(node => {
        node.attribute("pane").unwrap_or("topLeft") == position
      })
      is Some(node) {
      markup.write_view(current.document.source_view(node.start, node.end))
    }
  }
  self.commit_split_view(index, replace_pane_view(tree, markup.to_string()))
}

///|
fn Session::commit_split_view(
  self : Session,
  index : Int32,
  change : @xml.SourceChange,
) -> Json raise @failure.Failure {
  guard self.revision < 2147483647 else {
    @failure.reject("limit-exceeded", "Workbook revision exhausted")
  }
  let sheet = self.sheets[index]
  let (document, edit) = sheet.document.edit_source([change])
  let sheets = self.sheets.copy()
  sheets[index] = Sheet::read(
    sheet.id,
    sheet.name,
    sheet.state,
    document,
    self.strings,
    self.styles.length(),
  )
  self.validate(sheets)
  let selection = self.selection_snapshot()
  let payload = edit.payload_bytes() + 2 * selection.history_bytes()
  guard payload <= 4194304 else {
    @failure.reject("limit-exceeded", "Edit exceeds history payload budget")
  }
  self.record_history({
    before_content_revision: self.content_revision,
    after_content_revision: self.revision + 1,
    view_only: true,
    before_volatile: Map([]),
    after_volatile: Map([]),
    before_external: self.external_bindings,
    after_external: self.external_bindings,
    edits: [(sheet.id, edit)],
    created: None,
    created_parts: Map([]),
    deleted: None,
    removed: Map([]),
    removed_media: Map([]),
    before_removed: self.removed.copy(),
    after_removed: self.removed.copy(),
    added_media: Map([]),
    bytes: payload.to_int(),
    before: selection,
    after: selection,
    before_picture: self.drawing_selection,
    after_picture: self.drawing_selection,
    sparse_deltas: [],
    sparse_cache_deltas: [],
    before_dimension: None,
    after_dimension: None,
    materialized_edits: None,
  })
  self.sheets = sheets
  self.grid = None
  self.read_cache = None
  self.revision += 1
  self.content_revision = self.revision
  self.query()
}
