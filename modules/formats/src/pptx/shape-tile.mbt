///|
#derive(Eq, Debug)
pub struct ImageTile {
  sx : Double
  sy : Double
  tx : Double
  ty : Double
  align : String
  flip : String
}

///|
pub extend ImageTile with Eq::{equal, not_equal}

///|
pub extend ImageTile with Debug::{to_repr}

///|
priv struct TileGrid {
  width : Double
  height : Double
  x : Double
  y : Double
  left : Double
  top : Double
  columns : Int32
  rows : Int32
}

///|
fn ImageTile::default() -> ImageTile {
  { sx: 100000, sy: 100000, tx: 0, ty: 0, align: "tl", flip: "none", }
}

///|
fn read_image_tile(tile : Ref) -> ImageTile raise @failure.Failure {
  guard tile.node.attributes.all(a => {
      a.uri.is_empty() &&
      ["sx", "sy", "tx", "ty", "algn", "flip"].contains(a.name)
    }) &&
    tile.tree.children.get(tile.node.id).unwrap_or([]).is_empty() else {
    @failure.reject(
      "unsupported-style", "Unknown image tile metadata is protected",
    )
  }
  let align = tile.node.attribute("algn").unwrap_or("tl")
  let flip = tile.node.attribute("flip").unwrap_or("none")
  guard valid_image_tile_alignment(align) &&
    ["none", "x", "y", "xy"].contains(flip) else {
    @failure.reject("unsupported-style", "Unknown image tile alignment or flip")
  }
  {
    sx: number(tile.node.attribute("sx").unwrap_or("100000"), 1, 100000000),
    sy: number(tile.node.attribute("sy").unwrap_or("100000"), 1, 100000000),
    tx: number(tile.node.attribute("tx").unwrap_or("0"), -182880000, 182880000),
    ty: number(tile.node.attribute("ty").unwrap_or("0"), -182880000, 182880000),
    align,
    flip,
  }
}

///|
fn ImageTile::markup(self : ImageTile) -> String {
  "<a:tile xmlns:a=\"\{drawing_uri}\" sx=\"\{self.sx.round().to_int64()}\" sy=\"\{self.sy.round().to_int64()}\" tx=\"\{self.tx.round().to_int64()}\" ty=\"\{self.ty.round().to_int64()}\" algn=\"\{self.align}\" flip=\"\{self.flip}\"/>"
}

///|
fn ImageTile::grid(
  self : ImageTile,
  shape_width : Double,
  shape_height : Double,
  pixels : (Int32, Int32),
) -> TileGrid {
  // ONLYOFFICE uses 96 DPI rather than embedded image DPI for texture sizing.
  let raw_width = pixels.0.to_double() * 0.75 * self.sx / 100000
  let raw_height = pixels.1.to_double() * 0.75 * self.sy / 100000
  let columns = shape_width / raw_width
  let rows = shape_height / raw_height
  let scale = (columns * rows / 32768)
    .sqrt()
    .max(columns / 16384)
    .max(rows / 16384)
    .max(1)
  let width = raw_width * scale
  let height = raw_height * scale
  let ax = if ["t", "ctr", "b"].contains(self.align) {
    0.5
  } else if ["tr", "r", "br"].contains(self.align) {
    1.0
  } else {
    0.0
  }
  let ay = if ["l", "ctr", "r"].contains(self.align) {
    0.5
  } else if ["bl", "b", "br"].contains(self.align) {
    1.0
  } else {
    0.0
  }
  let x = (shape_width - width) * ax + self.tx / 12700
  let y = (shape_height - height) * ay + self.ty / 12700
  let left = (-x / width).floor()
  let top = (-y / height).floor()
  let columns = ((shape_width - x) / width).ceil() - left
  let rows = ((shape_height - y) / height).ceil() - top
  {
    width,
    height,
    x: x + left * width,
    y: y + top * height,
    left,
    top,
    columns: columns.to_int(),
    rows: rows.to_int(),
  }
}

///|
fn Session::tile_sizes(
  self : Session,
  slide : Slide,
  media~ : Map[String, Bytes] = self.media,
  width~ : Double = self.width,
  height~ : Double = self.height,
) -> Map[String, (Int32, Int32)] raise @failure.Failure {
  let sizes : Map[String, (Int32, Int32)] = Map([])
  let entries : Array[(String, ImageTile, @layout.Border, Bool)] = []
  if slide.background is Picture(key, _, _, Some(tile), _) {
    entries.push((key, tile, { x: 0, y: 0, width, height, }, false))
  }
  for object in slide.objects {
    if object.hidden {
      continue
    }
    if object.image is Some(key) &&
      object.geometry is Some(geometry) &&
      !object.geometry_missing {
      if object.tile is Some(tile) {
        let (bounds, inverse) = object.image_paint_frame(geometry)
        entries.push((key, tile, bounds, inverse is Some(_)))
      } else if !object.image_rotates_with_shape() {
        ignore(object.image_paint_frame(geometry))
      }
    }
  }
  let mut cells = 0L
  for (key, tile, bounds, fixed) in entries {
    let pixels = sizes
      .get(key)
      .unwrap_or_else(() => {
        let source_key = raster_source_key(key)
        let source = media
          .get(source_key)
          .unwrap_or_else(() => self.opc.read(source_key))
        let (width, height) = match @image.tiff_rgb_dimensions(source) {
          Some(size) => size
          None => {
            let (_, _, width, height) = raster_image_info(source)
            (width, height)
          }
        }
        sizes[key] = (width, height)
        (width, height)
      })
    let grid = tile.grid(bounds.width, bounds.height, pixels)
    cells += grid.columns.to_int64() * grid.rows.to_int64()
    guard cells <= 65536L else {
      @failure.reject("limit-exceeded", image_tile_limit_message)
    }
    if fixed {
      let x = bounds.x + grid.x
      let y = bounds.y + grid.y
      guard [
        x,
        y,
        x + grid.width * grid.columns.to_double(),
        y + grid.height * grid.rows.to_double(),
      ].all(value => value.abs() <= 1.0e9) else {
        @failure.reject("limit-exceeded", image_tile_bounds_message)
      }
    }
  }
  sizes
}

///|
fn ImageTile::paint(
  tile : ImageTile,
  key : String,
  opacity : Double,
  width : Double,
  height : Double,
  pixels : (Int32, Int32),
  direct_placement~ : Bool = true,
) -> Array[@layout.PositionedPrimitive] {
  let grid = tile.grid(width, height, pixels)
  let result : Array[@layout.PositionedPrimitive] = []
  // A repeated unmirrored texture needs only image placements. Keep a single
  // cell in its own scope so the caller's clip is not folded into a source crop.
  if direct_placement &&
    tile.flip == "none" &&
    (grid.rows > 1 || grid.columns > 1) {
    for row in 0..<grid.rows {
      let y = grid.y + row.to_double() * grid.height
      for column in 0..<grid.columns {
        result.push(
          Image(
            {
              key,
              interpolate: None,
              x: grid.x + column.to_double() * grid.width,
              y,
              width: grid.width,
              height: grid.height,
            },
            opacity,
          ),
        )
      }
    }
    return result
  }
  for row in 0..<grid.rows {
    let index_y = grid.top + row.to_double()
    let flip_y = ["y", "xy"].contains(tile.flip) &&
      index_y != (index_y / 2).floor() * 2
    for column in 0..<grid.columns {
      let index_x = grid.left + column.to_double()
      let flip_x = ["x", "xy"].contains(tile.flip) &&
        index_x != (index_x / 2).floor() * 2
      result.push(
        Transform({
          a: if flip_x {
            -1
          } else {
            1
          },
          b: 0,
          c: 0,
          d: if flip_y {
            -1
          } else {
            1
          },
          e: grid.x +
          (column.to_double() + (if flip_x { 1.0 } else { 0.0 })) * grid.width,
          f: grid.y +
          (row.to_double() + (if flip_y { 1.0 } else { 0.0 })) * grid.height,
        }),
      )
      result.push(
        Image(
          {
            key,
            interpolate: None,
            x: 0,
            y: 0,
            width: grid.width,
            height: grid.height,
          },
          opacity,
        ),
      )
      result.push(Restore)
    }
  }
  result
}

///|
fn check_image_fill_mode(mode : String) -> Unit raise @failure.Failure {
  guard ["stretch", "tile"].contains(mode) else {
    @failure.reject("invalid-operation", "Unknown image fill mode")
  }
}

///|
fn image_fill_mode_change(
  fill : Ref,
  mode : String,
) -> @xml.SourceChange raise @failure.Failure {
  let previous = fill.child(if mode == "tile" { "stretch" } else { "tile" })
  paint_child_change(
    fill,
    previous.map(value => value.node),
    if mode == "tile" {
      ImageTile::default().markup()
    } else {
      "<a:stretch xmlns:a=\"\{drawing_uri}\"><a:fillRect/></a:stretch>"
    },
    ["extLst"],
  )
}

///|
let local_image_fill_required = "Set a local image fill before changing its mode"

///|
fn Object::local_image_fill(self : Object) -> Ref? {
  if self.image is Some(_) &&
    self.fill_source is Some((fill, _)) &&
    fill.tree.part == self.source.tree.part &&
    self.source.tree
    .all(self.source.node.id, "spPr", uri=presentation_uri)
    .get(0)
    is Some(properties) &&
    fill.node.parent == properties.id {
    Some(fill)
  } else {
    None
  }
}

///|
fn Session::set_image_fill_mode(
  self : Session,
  mode : String,
) -> Json raise @failure.Failure {
  check_image_fill_mode(mode)
  let targets = self.image_fill_targets()
  let changes : Array[@xml.SourceChange] = []
  for object in targets {
    guard object.local_image_fill() is Some(fill) else {
      @failure.reject("protected-content", local_image_fill_required)
    }
    if mode == "stretch" {
      let geometry = object.geometry.unwrap()
      check_image_crop_bounds(
        geometry.width,
        geometry.height,
        object.crop,
        insets=object.insets,
      )
    }
    if (if object.tile is Some(_) { "tile" } else { "stretch" }) == mode {
      continue
    }
    changes.push(image_fill_mode_change(fill, mode))
  }
  if changes.is_empty() {
    return self.query()
  }
  let original = self.current()
  let (candidate, edit) = self.prepare(original, changes)
  self.commit(candidate, edit, self.selection)
  self.query()
}
