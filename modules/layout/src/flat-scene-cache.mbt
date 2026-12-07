///|
pub struct SceneBlockCache {
  priv blocks : Map[String, SceneBlock]
  priv viewport : (Double, Double, StrokeRaster, GlyphRaster)?
}

///|
priv struct SceneBlock {
  source : Array[PositionedPrimitive]
  bytes : Bytes
  strings : Array[(Int32, String, Int32)]
  hash : UInt64
  bounds : Border
  count : Int32
}

///|
priv struct SceneBlocks {
  sources : Map[String, Array[PositionedPrimitive]]
  previous : Map[String, SceneBlock]
  next : Map[String, SceneBlock]
  mut bytes : Int32
}

///|
priv struct SceneStringSlots {
  items : Array[(Int32, String, Int32)]
  mut reusable : Bool
}

///|
/// Encode a single slide region with immutable, separately painted primitives
/// as the identity of each retained node. Callers keep the region geometry,
/// raster settings and font resources stable while sharing a cache.
/// ```mbt check
/// test "FlatScene encodes empty regions consistently with retained blocks" {
///   let (encoded, cache) = @layout.flat_scene_blocks([], Map([]))
///   let (repeated, _) = @layout.flat_scene_blocks([], Map([]), previous=cache)
///   assert_eq(encoded, @layout.flat_scene([]))
///   assert_eq(repeated, encoded)
/// }
/// ```
pub fn flat_scene_blocks(
  regions : Array[DrawingRegion],
  sources : Map[String, Array[PositionedPrimitive]],
  previous? : SceneBlockCache,
) -> (Bytes, SceneBlockCache) {
  let next = Map([])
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
    Some({
      sources,
      previous: previous.map(cache => cache.blocks).unwrap_or(Map([])),
      next,
      bytes: 0,
    })
  } else {
    None
  }
  let encoded = encode_scene(regions, false, None, blocks?)
  (encoded, { blocks: next, viewport, })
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
      source,
      bytes,
      strings: slots.items,
      hash: self.hash,
      bounds,
      count: node.end - node.start,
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
  blocks : SceneBlocks?,
) -> Border {
  guard blocks is Some(blocks) &&
    blocks.sources.get(node.nodeId) is Some(source) &&
    blocks.bytes < 4194304 else {
    self.command_span(region.commands, node.start, node.end)
    return scene_paint_bounds(region, node.start, node.end)
  }
  let (bounds, entry) = if blocks.previous.get(node.nodeId) is Some(block) &&
    physical_equal(block.source, source) &&
    block.count == node.end - node.start {
    self.write_scene_block(block)
    (block.bounds, Some(block))
  } else {
    self.encode_scene_block(region, node, source)
  }
  if entry is Some(entry) && entry.bytes.length() <= 4194304 - blocks.bytes {
    blocks.bytes += entry.bytes.length()
    blocks.next[node.nodeId] = entry
  }
  bounds
}
