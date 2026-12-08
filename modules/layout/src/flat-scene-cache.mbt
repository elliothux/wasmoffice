///|
pub struct SceneBlockCache {
  priv blocks : Array[SceneBlock?]
  priv viewport : (Double, Double, StrokeRaster, GlyphRaster)?
  priv bytes : Int32
}

///|
priv struct SceneBlock {
  node : String
  source : Array[PositionedPrimitive]
  bytes : Bytes
  strings : Array[(Int32, String, Int32)]
  hash : UInt64
  bounds : Border
  count : Int32
  mut directory : (Int32, Int32, Int32, Bytes)?
}

///|
priv struct SceneBlocks {
  sources : Array[Array[PositionedPrimitive]]
  previous : SceneBlockCache?
  next : Array[SceneBlock?]
  mut source_index : Int32
  mut bytes : Int32
}

///|
priv struct SceneStringSlots {
  items : Array[(Int32, String, Int32)]
  mut reusable : Bool
}

///|
/// Encode a single slide region with immutable, separately painted primitives
/// in paint order as the identity of each retained node. Callers keep the region geometry,
/// raster settings and font resources stable while sharing a cache.
/// ```mbt check
/// test "FlatScene encodes empty regions consistently with retained blocks" {
///   let (encoded, cache) = @layout.flat_scene_blocks([], [])
///   let (repeated, _) = @layout.flat_scene_blocks([], [], previous=cache)
///   assert_eq(encoded, @layout.flat_scene([]))
///   assert_eq(repeated, encoded)
/// }
/// ```
pub fn flat_scene_blocks(
  regions : Array[DrawingRegion],
  sources : Array[Array[PositionedPrimitive]],
  previous? : SceneBlockCache,
) -> (Bytes, SceneBlockCache) {
  let next = []
  let viewport = if regions is [region] {
    Some((region.width, region.height, region.strokeRaster, region.glyphRaster))
  } else {
    None
  }
  let blocks = if viewport is Some((width, height, stroke, glyph)) {
    let previous = previous.filter(cache => {
      cache.viewport is Some((w, h, s, g)) &&
      w == width &&
      h == height &&
      physical_equal(stroke, s) &&
      physical_equal(glyph, g)
    })
    Some({ sources, previous, next, source_index: 0, bytes: 0, })
  } else {
    None
  }
  let encoded = encode_scene(regions, false, None, blocks?)
  (
    encoded,
    {
      blocks: next,
      viewport,
      bytes: blocks.map(cache => cache.bytes).unwrap_or(0),
    },
  )
}

///|
fn SceneWriter::write_scene_block(
  self : SceneWriter,
  block : SceneBlock,
) -> Unit {
  let mut cursor = 0
  for (offset, value, original) in block.strings {
    let index = self.string_id(value)
    if index != original {
      self.words.write_bytesview(block.bytes[cursor:offset])
      self.words.write_int_le(index)
      cursor = offset + 4
    }
  }
  self.words.write_bytesview(block.bytes[cursor:])
  self.hash = block.hash
}

///|
fn SceneWriter::encode_scene_block(
  self : SceneWriter,
  region : DrawingRegion,
  node : SceneSpan,
  source : Array[PositionedPrimitive],
) -> (Border, SceneBlock?) {
  let parent = self.words
  let words = @scene_buffer.Buffer()
  let slots : SceneStringSlots = { items: [], reusable: true, }
  self.words = words
  self.slots = Some(slots)
  self.command_span(region.commands, node.start, node.end)
  self.words = parent
  self.slots = None
  let bytes = words.to_bytes()
  parent.write_bytesview(bytes[:])
  let bounds = scene_paint_bounds(region, node.start, node.end)
  let entry = if slots.reusable {
    Some({
      node: node.nodeId,
      source,
      bytes,
      strings: slots.items,
      hash: self.hash,
      bounds,
      count: node.end - node.start,
      directory: None,
    })
  } else {
    None
  }
  (bounds, entry)
}

///|
fn SceneWriter::write_scene_node(
  self : SceneWriter,
  region : DrawingRegion,
  node : SceneSpan,
  index : Int32,
  blocks : SceneBlocks?,
) -> Border {
  guard blocks is Some(blocks) &&
    blocks.sources.get(blocks.source_index) is Some(source) &&
    source.get(0) is Some(SceneBoundary(key)) &&
    key == node.nodeId &&
    blocks.bytes < 4194304 else {
    if blocks is Some(blocks) {
      blocks.next.push(None)
    }
    self.command_span(region.commands, node.start, node.end)
    return scene_paint_bounds(region, node.start, node.end)
  }
  blocks.source_index += 1
  let (bounds, entry) = if blocks.previous.bind(cache => cache.blocks.get(index))
    is Some(Some(block)) &&
    block.node == node.nodeId &&
    physical_equal(block.source, source) &&
    block.count == node.end - node.start {
    self.write_scene_block(block)
    (block.bounds, Some(block))
  } else {
    self.encode_scene_block(region, node, source)
  }
  if entry is Some(entry) && entry.bytes.length() + 56 <= 4194304 - blocks.bytes {
    blocks.bytes += entry.bytes.length() + 56
    blocks.next.push(Some(entry))
  } else {
    blocks.next.push(None)
  }
  bounds
}

///|
fn write_scene_directory_entry(
  directory : @scene_buffer.Buffer,
  id : Int32,
  offset : Int32,
  end : Int32,
  count : Int32,
  hash : UInt64,
  bounds : Border,
  block : SceneBlock?,
) -> Unit {
  if block is Some(block) &&
    block.directory is Some((previous_id, previous_offset, previous_end, bytes)) &&
    previous_id == id &&
    previous_offset == offset &&
    previous_end == end {
    directory.write_bytesview(bytes[:])
    return
  }
  let buffer = if block is Some(_) {
    @scene_buffer.Buffer(capacity=56)
  } else {
    directory
  }
  buffer.write_int_le(id)
  buffer.write_int_le(offset)
  buffer.write_int_le(end)
  buffer.write_int_le(count)
  buffer.write_uint64_le(hash)
  buffer.write_double_le(bounds.x)
  buffer.write_double_le(bounds.y)
  buffer.write_double_le(bounds.width)
  buffer.write_double_le(bounds.height)
  if block is Some(block) {
    let bytes = buffer.to_bytes()
    block.directory = Some((id, offset, end, bytes))
    directory.write_bytesview(bytes[:])
  }
}
