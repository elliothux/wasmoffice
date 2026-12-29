///|
priv struct SceneWriter {
  mut words : @scene_buffer.Buffer
  pool : @scene_buffer.Buffer
  strings : Map[String, Int32]
  mut hash : UInt64
  wide : Bool
  mut slots : SceneStringSlots?
}

///|
fn SceneWriter::mix(self : SceneWriter, word : UInt64) -> Unit {
  self.hash = (self.hash ^ word) * 1099511628211UL
}

///|
fn SceneWriter::int(self : SceneWriter, value : Int32) -> Unit {
  self.words.write_int_le(value)
  self.mix(value.to_uint64())
}

///|
fn SceneWriter::number(self : SceneWriter, value : Double) -> Unit {
  if self.wide {
    self.words.write_double_le(value)
    self.mix(value.reinterpret_as_uint64())
  } else {
    let value = Float::from_double(value)
    self.words.write_float_le(value)
    self.mix(value.reinterpret_as_uint().to_uint64())
  }
}

///|
fn SceneWriter::bool(self : SceneWriter, value : Bool) -> Unit {
  self.int(if value { 1 } else { 0 })
}

///|
fn SceneWriter::string_id(self : SceneWriter, value : String) -> Int32 {
  self.strings.get_or_init(value, () => {
    let bytes = @utf8.encode(value)
    self.pool.write_int_le(bytes.length())
    self.pool.write_bytesview(bytes[:])
    self.strings.length()
  })
}

///|
fn SceneWriter::string(self : SceneWriter, value : String) -> Unit {
  let index = self.string_id(value)
  if self.slots is Some(slots) {
    slots.items.push((self.words.length(), value, index))
  }
  self.words.write_int_le(index)
  self.mix(value.hash().to_uint64())
}

///|
fn SceneWriter::numbers(self : SceneWriter, values : ArrayView[Double]) -> Unit {
  for value in values {
    self.number(value)
  }
}

///|
fn SceneWriter::rect(self : SceneWriter, rect : Border) -> Unit {
  self.numbers([rect.x, rect.y, rect.width, rect.height])
}

///|
fn SceneWriter::matrix(self : SceneWriter, matrix : Matrix) -> Unit {
  self.numbers([matrix.a, matrix.b, matrix.c, matrix.d, matrix.e, matrix.f])
}

///|
fn SceneWriter::path(self : SceneWriter, path : Array[PathSegment]) -> Unit {
  self.int(path.length())
  for segment in path {
    match segment {
      Move(x, y) => {
        self.int(0)
        self.numbers([x, y])
      }
      Line(x, y) => {
        self.int(1)
        self.numbers([x, y])
      }
      Cubic(x1, y1, x2, y2, x, y) => {
        self.int(2)
        self.numbers([x1, y1, x2, y2, x, y])
      }
      Close => self.int(3)
    }
  }
}

///|
fn SceneWriter::stops(self : SceneWriter, source : Array[GradientStop]) -> Unit {
  let stops = drawing_gradient_stops(source)
  self.int(stops.length())
  for stop in stops {
    self.number(stop.position)
    self.string(stop.color)
    self.number(stop.opacity)
  }
}

///|
fn SceneWriter::shading(self : SceneWriter, shading : GradientClip?) -> Unit {
  if shading is Some({ axial: Some(axial), }) {
    self.int(axial.transforms.length())
    for matrix in axial.transforms {
      self.matrix(matrix)
    }
    self.numbers([axial.startX, axial.endX, axial.y])
    self.bool(axial.startBounded)
    self.bool(axial.endBounded)
  } else {
    self.int(-1)
  }
}

///|
fn SceneWriter::style(self : SceneWriter, style : DrawStyle) -> Unit {
  self.numbers([style.fillAlpha, style.strokeAlpha])
  self.bool(style.evenOdd)
  self.int(style.cap)
  self.int(style.join)
  self.number(style.miter)
  self.int(style.dash.length())
  self.numbers(style.dash[:])
  self.number(style.dashOffset)
  self.int(
    match style.blend {
      Normal => 0
      Multiply => 1
      Difference => 2
      Overlay => 3
      Darken => 4
      SoftLight => 5
      Color => 6
    },
  )
}

///|
fn SceneWriter::glyphs(self : SceneWriter, glyphs : Array[DrawGlyph]) -> Unit {
  self.int(glyphs.length())
  let mut start = 0
  while start < glyphs.length() {
    let first = glyphs[start]
    let mut end = start + 1
    while end < glyphs.length() {
      let glyph = glyphs[end]
      if glyph.upem != first.upem ||
        glyph.fontBounds != first.fontBounds ||
        glyph.strokeWidth != first.strokeWidth ||
        glyph.scaleX != first.scaleX ||
        glyph.scaleY != first.scaleY {
        break
      }
      end += 1
    }
    self.int(end - start)
    self.int(first.upem)
    self.bool(first.fontBounds is Some(_))
    if first.fontBounds is Some((left, top, right, bottom)) {
      self.int(left)
      self.int(top)
      self.int(right)
      self.int(bottom)
    }
    self.numbers([first.strokeWidth, first.scaleX, first.scaleY])
    for i in start..<end {
      let glyph = glyphs[i]
      self.string(glyph.outline)
      self.numbers([glyph.x, glyph.y])
    }
    start = end
  }
}

///|
fn SceneWriter::bounds(
  self : SceneWriter,
  bounds : (Double, Double, Double, Double),
) -> Unit {
  let (left, top, right, bottom) = bounds
  self.numbers([left, top, right, bottom])
}

///|
fn SceneWriter::paint_path(
  self : SceneWriter,
  path : Array[PathSegment],
  fill : String,
  stroke : String,
  width : Double,
  kind : Int32,
) -> Unit {
  self.int(kind)
  self.path(path)
  self.string(fill)
  self.string(stroke)
  self.number(width)
  let (geometry, non_rectangular) = if stroke.is_empty() {
    (None, false)
  } else {
    stroke_geometry(path)
  }
  self.string(geometry.unwrap_or(""))
  self.bool(non_rectangular)
}

///|
fn SceneWriter::clip_path(
  self : SceneWriter,
  path : Array[PathSegment],
  even_odd : Bool,
  shading : GradientClip?,
) -> Unit {
  self.int(15)
  self.bool(even_odd)
  let rectangle = clip_rectangle(path[:])
  self.bool(rectangle is Some(_))
  match rectangle {
    Some(bounds) => self.bounds(bounds)
    None => self.path(path)
  }
  self.shading(shading)
}

///|
fn SceneWriter::commands(
  self : SceneWriter,
  commands : Array[DrawCommand],
) -> Unit {
  self.int(commands.length())
  self.command_span(commands, 0, commands.length())
}

///|
fn SceneWriter::nested(
  self : SceneWriter,
  commands : Array[DrawCommand],
) -> Unit {
  if self.slots is Some(slots) {
    slots.reusable = false
    self.slots = None
  }
  let parent = self.words
  let body = @scene_buffer.Buffer()
  self.words = body
  self.commands(commands)
  self.words = parent
  self.int(body.length())
  self.words.write_iter(body.view().iter())
}

///|
fn SceneWriter::command_span(
  self : SceneWriter,
  commands : Array[DrawCommand],
  start : Int32,
  end : Int32,
) -> Unit {
  let mut index = start
  while index < end {
    if self.image_row(commands, index, end) is Some(next) {
      index = next
      continue
    }
    let command = commands[index]
    index += 1
    match command {
      FillRect(rect, screen_fractional~) => {
        self.int(0)
        self.numbers([rect.x, rect.y, rect.width, rect.height])
        self.string(rect.color)
        self.bool(screen_fractional)
      }
      GradientRect(rect, stops) => {
        self.int(1)
        self.rect(rect)
        self.stops(stops)
      }
      RadialGradientRect(rect, stops, circles~) => {
        self.int(2)
        self.rect(rect)
        self.stops(stops)
        let x = rect.x + rect.width / 2
        let y = rect.y + rect.height / 2
        self.numbers(
          circles.unwrap_or([
            x,
            y,
            RADIAL_GRADIENT_INNER_RADIUS,
            x,
            y,
            rect.width.max(rect.height) / 2,
          ])[:],
        )
      }
      PatternRect(rect, period, mask, zero, one, screen_device~) => {
        self.int(3)
        self.rect(rect)
        self.number(period)
        self.int(mask.length())
        self.words.write_bytesview(mask[:])
        for byte in mask {
          self.mix(byte.to_int().to_uint64())
        }
        self.string(zero)
        self.string(one)
        self.bool(screen_device)
      }
      StrokeRect(rect, color, width, screen_fractional~) => {
        self.int(4)
        self.rect(rect)
        self.string(color)
        self.number(width)
        self.bool(screen_fractional)
      }
      Glyphs(x, y, color, glyphs) => {
        self.int(5)
        self.numbers([x, y])
        self.string(color)
        self.glyphs(glyphs)
      }
      Image(image, crop~, preserve_pixels~) => {
        self.int(6)
        self.numbers([image.x, image.y, image.width, image.height])
        self.string(image.key)
        self.int(
          match image.interpolate {
            None => -1
            Some(false) => 0
            Some(true) => 1
          },
        )
        self.bool(preserve_pixels && image.interpolate is None)
        self.bool(crop is Some(_))
        if crop is Some((clip, visible)) {
          self.rect(clip)
          self.rect(visible)
        }
      }
      BitmapGlyph(image, ppem_x~, ppem_y~, opacity~) => {
        self.int(26)
        self.numbers([image.x, image.y, image.width, image.height])
        self.string(image.key)
        self.int(
          match image.interpolate {
            None => -1
            Some(false) => 0
            Some(true) => 1
          },
        )
        self.int(ppem_x)
        self.int(ppem_y)
        self.number(opacity)
      }
      Path(path, fill, stroke, width) =>
        self.paint_path(path, fill, stroke, width, 7)
      OutlinedPath(path, fill, stroke, width, outline) => {
        self.paint_path(path, fill, stroke, width, 20)
        self.path(outline)
        let bounds = if fill.is_empty() { None } else { linear_bounds(path) }
        self.bool(bounds is Some(_))
        if bounds is Some(bounds) {
          self.bounds(bounds)
        }
      }
      FilledOutline(_, fill, _, _, outline) =>
        self.paint_path(outline, fill, "", 0, 7)
      DashedPath(path, fill, stroke, width, pieces) => {
        self.paint_path(path, fill, stroke, width, 21)
        self.int(pieces.length())
        for points in pieces {
          self.int(points.length())
          for (x, y) in points {
            self.numbers([x, y])
          }
        }
      }
      RectangleDashedPath(path, fill, stroke, width, spans) => {
        self.paint_path(path, fill, stroke, width, 22)
        self.int(spans.length())
        for (edge, length, start, end, join) in spans {
          self.int(edge)
          self.numbers([length, start, end])
          self.bool(join)
        }
      }
      TextRule(path, color, width) =>
        self.paint_path(path, "", color, width, 23)
      Transform(matrix) => {
        self.int(8)
        self.matrix(matrix)
      }
      ClipRect(rect) => {
        self.int(9)
        self.rect(rect)
        self.shading(None)
      }
      ImageFrame(rect) => {
        self.int(25)
        self.rect(rect)
      }
      GradientClipRect(rect, shading) => {
        self.int(9)
        self.rect(rect)
        self.shading(Some(shading))
      }
      Style(style) => {
        self.int(10)
        self.style(style)
      }
      PixelCenters => self.int(11)
      IntegerScreenGlyphs => self.int(12)
      Restore => self.int(13)
      ClipPath(path, even_odd) => self.clip_path(path, even_odd, None)
      GradientClipPath(path, even_odd, shading) =>
        self.clip_path(path, even_odd, Some(shading))
      Layer(opacity, commands) => {
        self.int(16)
        self.number(opacity)
        self.nested(commands)
      }
      Mask(mask, commands, luminosity~, backdrop~, transfer~) => {
        self.int(17)
        self.bool(luminosity)
        self.string(backdrop)
        self.string(transfer)
        self.nested(mask)
        self.nested(commands)
      }
      Tile(width, height, columns, rows, matrix, x, y, commands) => {
        self.int(18)
        self.numbers([width, height])
        self.int(columns)
        self.int(rows)
        self.matrix(matrix)
        self.numbers([x, y])
        self.bool(
          columns.to_int64() * rows.to_int64() * commands.length().to_int64() <=
          TileReplayWork.to_int64(),
        )
        self.nested(commands)
      }
      CachedDrawing(key, body) => {
        self.int(19)
        self.string(key)
        self.nested(body)
      }
    }
  }
}

///|
fn SceneWriter::image_row(
  self : SceneWriter,
  commands : Array[DrawCommand],
  start : Int32,
  limit : Int32,
) -> Int32? {
  guard commands[start] is Image(first, crop=None, preserve_pixels~) else {
    return None
  }
  let mut end = start + 1
  while end < limit &&
        commands.get(end)
        is Some(Image(next, crop=None, preserve_pixels=preserve)) &&
        next.key == first.key &&
        next.interpolate == first.interpolate &&
        preserve == preserve_pixels &&
        next.y == first.y &&
        next.width == first.width &&
        next.height == first.height {
    end += 1
  }
  guard end - start > 1 else { return None }
  self.int(24)
  self.int(end - start)
  self.string(first.key)
  self.int(
    match first.interpolate {
      None => -1
      Some(false) => 0
      Some(true) => 1
    },
  )
  self.bool(preserve_pixels && first.interpolate is None)
  self.numbers([first.y, first.width, first.height])
  for index in start..<end {
    if commands[index] is Image(image, ..) {
      self.number(image.x)
    }
  }
  Some(end)
}

///|
fn SceneWriter::region_commands(
  self : SceneWriter,
  region : DrawingRegion,
  directory : @scene_buffer.Buffer,
  blocks : SceneBlocks?,
) -> Unit {
  let root = self.words.length()
  self.int(region.commands.length())
  let spans = if region.nodes.is_empty() {
    [{ nodeId: "content", start: 0, end: region.commands.length(), }]
  } else {
    region.nodes
  }
  directory.write_int_le(spans.length())
  let mut start = 0
  for index, node in spans {
    self.command_span(region.commands, start, node.start)
    self.hash = 14695981039346656037UL
    let offset = self.words.length() - root
    let bounds = self.write_scene_node(region, node, index, blocks)
    let end = self.words.length() - root
    let content_hash = self.hash
    write_scene_directory_entry(
      directory,
      self.string_id(node.nodeId),
      offset,
      end,
      node.end - node.start,
      content_hash,
      bounds,
      blocks.bind(cache => cache.next[index]),
    )
    start = node.end
  }
  self.command_span(region.commands, start, region.commands.length())
}

///|
fn min_path_bytes(path : Array[PathSegment], num_bytes : Int64) -> Int64 {
  let mut total = 4L
  for segment in path {
    total += match segment {
      Move(_, _) | Line(_, _) => 4L + 2L * num_bytes
      Cubic(_, _, _, _, _, _) => 4L + 6L * num_bytes
      Close => 4L
    }
  }
  total
}

///|
fn min_commands_bytes(
  commands : Array[DrawCommand],
  num_bytes : Int64,
) -> Int64 {
  let mut total = 0L
  for cmd in commands {
    total += match cmd {
      FillRect(_, ..) => 12L + 4L * num_bytes
      StrokeRect(_, _, _, ..) => 12L + 5L * num_bytes
      GradientRect(_, _) => 8L + 4L * num_bytes
      RadialGradientRect(_, _, ..) => 8L + 10L * num_bytes
      PatternRect(_, _, mask, _, _, ..) =>
        16L + 5L * num_bytes + mask.length().to_int64()
      Glyphs(_, _, _, glyphs) =>
        12L +
        2L * num_bytes +
        glyphs.length().to_int64() * (4L + 2L * num_bytes)
      Image(_, ..) => 4L
      BitmapGlyph(_, ..) => 20L + 5L * num_bytes
      Path(path, _, _, _) | TextRule(path, _, _) =>
        20L + num_bytes + min_path_bytes(path, num_bytes)
      OutlinedPath(path, _, _, _, outline) =>
        24L +
        num_bytes +
        min_path_bytes(path, num_bytes) +
        min_path_bytes(outline, num_bytes)
      FilledOutline(_, _, _, _, outline) =>
        20L + num_bytes + min_path_bytes(outline, num_bytes)
      DashedPath(path, _, _, _, pieces) => {
        let mut piece_bytes = 4L
        for pts in pieces {
          piece_bytes += 4L + pts.length().to_int64() * 2L * num_bytes
        }
        20L + num_bytes + min_path_bytes(path, num_bytes) + piece_bytes
      }
      RectangleDashedPath(path, _, _, _, spans) =>
        24L +
        num_bytes +
        min_path_bytes(path, num_bytes) +
        spans.length().to_int64() * (8L + 3L * num_bytes)
      Transform(_) => 4L + 6L * num_bytes
      ClipRect(_) | GradientClipRect(_, _) => 8L + 4L * num_bytes
      ImageFrame(_) => 4L + 4L * num_bytes
      Style(style) => 24L + (4L + style.dash.length().to_int64()) * num_bytes
      PixelCenters | IntegerScreenGlyphs | Restore => 4L
      ClipPath(path, _) | GradientClipPath(path, _, _) =>
        match clip_rectangle(path[:]) {
          Some(_) => 12L + 4L * num_bytes
          None => 12L + min_path_bytes(path, num_bytes)
        }
      Layer(_, children) =>
        12L + num_bytes + min_commands_bytes(children, num_bytes)
      Mask(mask, children, ..) =>
        32L +
        min_commands_bytes(mask, num_bytes) +
        min_commands_bytes(children, num_bytes)
      Tile(_, _, _, _, _, _, _, children) =>
        24L + 10L * num_bytes + min_commands_bytes(children, num_bytes)
      CachedDrawing(_, body) => 16L + min_commands_bytes(body, num_bytes)
    }
  }
  total
}

///|
/// Lower-bound estimate of encoded flat scene size in bytes without allocating
/// command/string buffers. Never exceeds the actual encoded byte length.
pub fn min_flat_scene_bytes(
  regions : Array[DrawingRegion],
  wide~ : Bool = false,
) -> Int64 {
  let num_bytes = if wide { 8L } else { 4L }
  let mut total = 28L
  for region in regions {
    total += 28L + min_commands_bytes(region.commands, num_bytes)
  }
  total
}

///|
/// Encode the scene as little-endian region offsets, numeric command words,
/// and a per-scene UTF-8 string table. PDF may request double coordinates.
pub fn flat_scene(
  regions : Array[DrawingRegion],
  wide~ : Bool = false,
  grid~ : (Array[Border], Array[Border])? = None,
) -> Bytes {
  encode_scene(regions, wide, grid)
}

///|
fn SceneWriter::region(
  self : SceneWriter,
  region : DrawingRegion,
  directory : @scene_buffer.Buffer,
  blocks : SceneBlocks?,
) -> Unit {
  self.words.write_double_le(region.width)
  self.words.write_double_le(region.height)
  self.int(
    match region.strokeRaster {
      IntegerStroke => 0
      FractionalStroke => 1
      CoverageStroke => 2
    },
  )
  self.int(
    match region.glyphRaster {
      IntegerGlyphs => 0
      FractionalGlyphs => 1
      CoverageGlyphs => 2
    },
  )
  self.bool(
    region.commands.get(0) is Some(ClipRect(rect) | GradientClipRect(rect, _)) &&
    rect.x == 0 &&
    rect.y == 0 &&
    rect.width == region.width &&
    rect.height == region.height,
  )
  self.region_commands(region, directory, blocks)
}

///|
fn encode_scene(
  regions : Array[DrawingRegion],
  wide : Bool,
  grid : (Array[Border], Array[Border])?,
  blocks? : SceneBlocks,
) -> Bytes {
  let capacity = blocks
    .bind(cache => cache.previous)
    .map(cache => cache.bytes)
    .unwrap_or(0)
  let writer : SceneWriter = {
    words: @scene_buffer.Buffer(capacity~),
    pool: @scene_buffer.Buffer(),
    strings: Map([]),
    hash: 0UL,
    wide,
    slots: None,
  }
  let directory = @scene_buffer.Buffer(
    capacity=regions.fold(init=0, (size, region) => {
      size + 4 + region.nodes.length().max(1) * 56
    }),
  )
  let offsets = []
  let mut repeated : (DrawingRegion, Bytes, Bytes)? = None
  for index, region in regions {
    offsets.push(writer.words.length())
    if repeated is Some((prior, commands, nodes)) &&
      physical_equal(prior, region) {
      writer.words.write_bytesview(commands[:])
      directory.write_bytesview(nodes[:])
    } else if blocks is None &&
      region.commands.length() <= 3 &&
      regions.get(index + 1) is Some(next) &&
      physical_equal(region, next) {
      // Region payloads use relative offsets and share the scene string table.
      let words = writer.words
      writer.words = @scene_buffer.Buffer()
      let nodes = @scene_buffer.Buffer()
      writer.region(region, nodes, None)
      let command_bytes = writer.words.to_bytes()
      let node_bytes = nodes.to_bytes()
      writer.words = words
      words.write_bytesview(command_bytes[:])
      directory.write_bytesview(node_bytes[:])
      repeated = Some((region, command_bytes, node_bytes))
    } else {
      writer.region(region, directory, blocks)
    }
  }
  let header_bytes = (7 + offsets.length()) * 4
  let commands = writer.words
  let nodes = header_bytes + commands.length()
  let geometry = nodes + directory.length()
  writer.words = directory
  if grid is Some((rects, clips)) {
    for group in [rects, clips] {
      writer.int(group.length())
      for rect in group {
        writer.words.write_double_le(rect.x)
        writer.words.write_double_le(rect.y)
        writer.words.write_double_le(rect.width)
        writer.words.write_double_le(rect.height)
      }
    }
  }
  let header = @scene_buffer.Buffer(capacity=header_bytes)
  header.write_int_le(0x3243444f)
  header.write_int_le(regions.length())
  header.write_int_le(nodes + directory.length())
  header.write_int_le(writer.strings.length())
  header.write_int_le(if wide { 1 } else { 0 })
  header.write_int_le(geometry)
  header.write_int_le(nodes)
  for offset in offsets {
    header.write_int_le(header_bytes + offset)
  }
  let output = Array(capacity=nodes + directory.length() + writer.pool.length())
  header.view().blit_to(output)
  commands.view().blit_to(output, dst_offset=header_bytes)
  directory.view().blit_to(output, dst_offset=nodes)
  writer.pool.view().blit_to(output, dst_offset=nodes + directory.length())
  Bytes::from_array(output)
}
