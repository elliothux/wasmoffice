///|
/// Immutable PPTX presentation domain model backed by `wasmoffice/core/sequence.PersistentSeq`.
///
/// Zero OOXML, spreadsheet, layout, font, view, storage, filesystem, or recovery dependencies.

///|
/// Immutable shape/series color value.
#derive(Debug, Eq, Compare, Hash)
pub(all) enum ShapeColor {
  Rgb(r~ : Byte, g~ : Byte, b~ : Byte, a~ : Byte)
  ThemeScheme(slot~ : String)
}

///|
/// Axis-aligned shape geometry in English Metric Units (1 inch = 914400 EMU).
#derive(Debug, Eq, Compare, Hash)
pub(all) struct ShapeBoundsEmu {
  x : Int64
  y : Int64
  cx : Int64
  cy : Int64
}

///|
/// Construct validated `ShapeBoundsEmu`, rejecting negative width or height.
pub fn ShapeBoundsEmu::new(
  x~ : Int64,
  y~ : Int64,
  cx~ : Int64,
  cy~ : Int64,
) -> ShapeBoundsEmu raise @base.CoreError {
  guard cx >= 0L && cy >= 0L else {
    raise @base.InvalidTarget(reason="shape extent must be non-negative")
  }
  { x, y, cx, cy, }
}

///|
/// Cached data series read directly from `ppt/charts/chartN.xml` without instantiating a workbook.
/// `values` and `x_values` preserve positional `<c:pt idx="k">` slots (`None` for sparse gaps).
#derive(Debug, Eq)
pub(all) struct ChartSeriesCache {
  name : String
  formula_ref : String
  plot_type : String
  values : ReadOnlyArray[Double?]
  x_values : ReadOnlyArray[Double?]
  color : ShapeColor?
}

///|
/// Cached chart payload stored on a chart shape for read-only inspection and preview.
/// `categories` preserves positional `<c:pt idx="k">` slots (`None` for sparse gaps).
#derive(Debug, Eq)
pub(all) struct ChartCacheData {
  title : String
  chart_type : String
  categories : ReadOnlyArray[String?]
  series : ReadOnlyArray[ChartSeriesCache]
}

///|
/// Presentation object classification.
#derive(Debug, Eq)
pub(all) enum ShapeKind {
  TextBox
  Rectangle
  Picture(rel_id~ : String, target_part~ : String)
  Chart(
    rel_id~ : String,
    chart_part~ : String,
    embedded_xlsx_part~ : String?,
    external_link~ : Bool,
    cache~ : ChartCacheData?,
  )
  SmartArt(data_part~ : String?, drawing_part~ : String?)
}

///|
/// Immutable shape entity keyed by PPTX `cNvPr/@id` within its owning slide.
#derive(Debug, Eq)
pub struct ShapeModel {
  shape_id : UInt32
  name : String
  kind : ShapeKind
  bounds_emu : ShapeBoundsEmu
  paragraphs : ReadOnlyArray[String]
  fill : ShapeColor?
  stroke : ShapeColor?
  stroke_width_emu : Int64
  picture_style : PictureStyle?
  table : TableModel?
  dirty : Bool
  dirty_text : Bool
  dirty_bounds : Bool
  dirty_picture_style : Bool
  dirty_table : Bool
  has_mce_fallback : Bool
}

///|
/// Construct an immutable `ShapeModel`.
pub fn ShapeModel::new(
  shape_id~ : UInt32,
  name~ : String,
  kind~ : ShapeKind,
  bounds_emu~ : ShapeBoundsEmu,
  paragraphs~ : ReadOnlyArray[String] = ReadOnlyArray::from_array([]),
  fill~ : ShapeColor? = None,
  stroke~ : ShapeColor? = None,
  stroke_width_emu~ : Int64 = 0L,
  picture_style~ : PictureStyle? = None,
  table~ : TableModel? = None,
  dirty~ : Bool = false,
  dirty_text~ : Bool = false,
  dirty_bounds~ : Bool = false,
  dirty_picture_style~ : Bool = false,
  dirty_table~ : Bool = false,
  has_mce_fallback~ : Bool = false,
) -> ShapeModel {
  {
    shape_id,
    name,
    kind,
    bounds_emu,
    paragraphs,
    fill,
    stroke,
    stroke_width_emu,
    picture_style,
    table,
    dirty,
    dirty_text,
    dirty_bounds,
    dirty_picture_style,
    dirty_table,
    has_mce_fallback,
  }
}

///|
/// Return whether this shape represents a SmartArt diagram object.
pub fn ShapeModel::is_smart_art(self : ShapeModel) -> Bool {
  match self.kind {
    SmartArt(..) => true
    _ => false
  }
}

///|
/// Return a copy of this shape with transformed bounds and MCE fallback flag.
pub fn ShapeModel::with_bounds_and_mce_fallback(
  self : ShapeModel,
  bounds_emu~ : ShapeBoundsEmu,
  has_mce_fallback~ : Bool,
) -> ShapeModel {
  { ..self, bounds_emu, has_mce_fallback, }
}

///|
/// Return a copy of this shape with replaced paragraph text and `dirty` flag.
pub fn ShapeModel::with_paragraphs(
  self : ShapeModel,
  paragraphs : ReadOnlyArray[String],
  dirty~ : Bool = true,
) -> ShapeModel {
  {
    ..self,
    paragraphs,
    dirty: self.dirty || dirty,
    dirty_text: self.dirty_text || dirty,
  }
}

///|
/// Return a copy of a chart shape with an updated `ChartCacheData`.
pub fn ShapeModel::with_chart_cache(
  self : ShapeModel,
  next_cache : ChartCacheData,
  dirty~ : Bool = true,
) -> ShapeModel raise @base.CoreError {
  match self.kind {
    Chart(rel_id~, chart_part~, embedded_xlsx_part~, external_link~, ..) =>
      {
        ..self,
        kind: Chart(
          rel_id~,
          chart_part~,
          embedded_xlsx_part~,
          external_link~,
          cache=Some(next_cache),
        ),
        dirty,
      }
    _ =>
      raise @base.InvalidTarget(
        reason="shape \{self.shape_id} is not a chart shape",
      )
  }
}

///|
/// Immutable relationship entry scoped to a single slide part.
#derive(Debug, Eq)
pub(all) struct SlideRelEntry {
  id : String
  rel_type : String
  target_part : String
  external : Bool
}

///|
/// Lazily hydrated content of a single slide.
#derive(Debug, Eq)
pub struct SlideData {
  slide_id : @base.NodeId
  part_path : String
  shapes : ReadOnlyArray[ShapeModel]
  rels : ReadOnlyArray[SlideRelEntry]
  media_targets : ReadOnlyArray[String]
  non_pic_rel_ids : ReadOnlyArray[String]
  revision : UInt64
}

///|
/// Construct a `SlideData` value.
pub fn SlideData::new(
  slide_id~ : @base.NodeId,
  part_path~ : String,
  shapes~ : ReadOnlyArray[ShapeModel] = ReadOnlyArray::from_array([]),
  rels~ : ReadOnlyArray[SlideRelEntry] = ReadOnlyArray::from_array([]),
  media_targets~ : ReadOnlyArray[String] = ReadOnlyArray::from_array([]),
  non_pic_rel_ids~ : ReadOnlyArray[String] = ReadOnlyArray::from_array([]),
  revision~ : UInt64 = 0UL,
) -> SlideData {
  {
    slide_id,
    part_path,
    shapes,
    rels,
    media_targets,
    non_pic_rel_ids,
    revision,
  }
}

///|
/// Look up a shape by exact PPTX `cNvPr/@id` (never by name).
pub fn SlideData::shape_by_id(
  self : SlideData,
  shape_id : UInt32,
) -> ShapeModel? {
  for shape in self.shapes {
    if shape.shape_id == shape_id {
      return Some(shape)
    }
  }
  None
}

///|
/// Count how many shapes on this slide carry `shape_id`.
pub fn SlideData::count_shape_id(self : SlideData, shape_id : UInt32) -> Int32 {
  let mut count = 0
  for shape in self.shapes {
    if shape.shape_id == shape_id {
      count += 1
    }
  }
  count
}

///|
/// Return a copy of this slide with updated shapes, relationships, media targets, and bumped revision.
pub fn SlideData::with_updates(
  self : SlideData,
  shapes~ : ReadOnlyArray[ShapeModel],
  rels~ : ReadOnlyArray[SlideRelEntry] = self.rels,
  media_targets~ : ReadOnlyArray[String] = self.media_targets,
) -> SlideData {
  {
    slide_id: self.slide_id,
    part_path: self.part_path,
    shapes,
    rels,
    media_targets,
    non_pic_rel_ids: self.non_pic_rel_ids,
    revision: self.revision + 1UL,
  }
}

///|
/// Lazy slot entry stored inside `PresentationState`'s persistent slide sequence.
#derive(Debug, Eq)
pub struct SlideSlot {
  slide_id : @base.NodeId
  part_path : String
  rel_id : String
  layout_part : String?
  master_part : String?
  loaded : SlideData?
  dirty : Bool
}

///|
/// Construct an unloaded `SlideSlot`.
pub fn SlideSlot::new(
  slide_id~ : @base.NodeId,
  part_path~ : String,
  rel_id~ : String,
  layout_part~ : String? = None,
  master_part~ : String? = None,
  loaded~ : SlideData? = None,
  dirty~ : Bool = false,
) -> SlideSlot {
  { slide_id, part_path, rel_id, layout_part, master_part, loaded, dirty, }
}

///|
/// Return a copy of this slot hydrated with lazily parsed `SlideData`.
pub fn SlideSlot::with_loaded(
  self : SlideSlot,
  data : SlideData,
  layout_part~ : String? = self.layout_part,
  master_part~ : String? = self.master_part,
  dirty~ : Bool = self.dirty,
) -> SlideSlot {
  {
    slide_id: self.slide_id,
    part_path: self.part_path,
    rel_id: self.rel_id,
    layout_part,
    master_part,
    loaded: Some(data),
    dirty,
  }
}

///|
/// Canonicalize OOXML theme color slot aliases (`bg1 -> lt1`, `tx1 -> dk1`, `bg2 -> lt2`, `tx2 -> dk2`).
pub fn canonical_theme_slot(slot : String) -> String {
  match slot {
    "bg1" => "lt1"
    "tx1" => "dk1"
    "bg2" => "lt2"
    "tx2" => "dk2"
    _ => slot
  }
}

///|
/// Immutable color/font table extracted from `ppt/theme/theme*.xml`.
/// Entries in `colors` and `dirty_slots` are kept sorted by canonical slot name.
#derive(Debug, Eq)
pub struct ThemeModel {
  part_path : String
  colors : ReadOnlyArray[(String, Byte, Byte, Byte)]
  major_font : String
  minor_font : String
  revision : UInt64
  dirty : Bool
  dirty_slots : ReadOnlyArray[String]
}

///|
/// Construct an immutable `ThemeModel`, canonicalizing and sorting `colors` and `dirty_slots`.
pub fn ThemeModel::new(
  part_path~ : String,
  colors~ : Array[(String, Byte, Byte, Byte)] = [],
  major_font~ : String = "",
  minor_font~ : String = "",
  revision~ : UInt64 = 0UL,
  dirty~ : Bool = false,
  dirty_slots~ : ReadOnlyArray[String] = ReadOnlyArray::from_array([]),
) -> ThemeModel {
  let dedup : Map[String, (Byte, Byte, Byte)] = Map([])
  for entry in colors {
    let key = canonical_theme_slot(entry.0)
    dedup[key] = (entry.1, entry.2, entry.3)
  }
  let keys : Array[String] = []
  for key, _ in dedup {
    keys.push(key)
  }
  keys.sort()
  let sorted : Array[(String, Byte, Byte, Byte)] = Array(capacity=keys.length())
  for key in keys {
    let (r, g, b) = dedup[key]
    sorted.push((key, r, g, b))
  }
  let dirty_set : Map[String, Bool] = Map([])
  for s in dirty_slots {
    dirty_set[canonical_theme_slot(s)] = true
  }
  let sorted_dirty : Array[String] = []
  for s, _ in dirty_set {
    sorted_dirty.push(s)
  }
  sorted_dirty.sort()
  {
    part_path,
    colors: ReadOnlyArray::from_array(sorted),
    major_font,
    minor_font,
    revision,
    dirty,
    dirty_slots: ReadOnlyArray::from_array(sorted_dirty),
  }
}

///|
/// Return whether `slot` (canonicalized) has been modified since opening.
pub fn ThemeModel::is_slot_dirty(self : ThemeModel, slot : String) -> Bool {
  let key = canonical_theme_slot(slot)
  for s in self.dirty_slots {
    if s == key {
      return true
    }
  }
  false
}

///|
/// Look up an RGB color tuple for `slot` (resolving standard aliases such as `bg1`/`tx1`).
pub fn ThemeModel::color(
  self : ThemeModel,
  slot : String,
) -> (Byte, Byte, Byte)? {
  let key = canonical_theme_slot(slot)
  for entry in self.colors {
    if entry.0 == key {
      return Some((entry.1, entry.2, entry.3))
    }
  }
  None
}

///|
/// Return a new `ThemeModel` with `slot` updated to `(r, g, b)`, recorded in `dirty_slots`,
/// and bumped revision.
pub fn ThemeModel::with_color(
  self : ThemeModel,
  slot : String,
  r : Byte,
  g : Byte,
  b : Byte,
) -> ThemeModel {
  let key = canonical_theme_slot(slot)
  let next : Array[(String, Byte, Byte, Byte)] = []
  let mut replaced = false
  for entry in self.colors {
    if entry.0 == key {
      next.push((key, r, g, b))
      replaced = true
    } else {
      next.push(entry)
    }
  }
  if !replaced {
    next.push((key, r, g, b))
  }
  let next_dirty : Array[String] = []
  for s in self.dirty_slots {
    next_dirty.push(s)
  }
  next_dirty.push(key)
  ThemeModel::new(
    part_path=self.part_path,
    colors=next,
    major_font=self.major_font,
    minor_font=self.minor_font,
    revision=self.revision + 1UL,
    dirty=true,
    dirty_slots=ReadOnlyArray::from_array(next_dirty),
  )
}

///|
/// Resolve a `ShapeColor` to concrete RGBA bytes using this theme palette.
pub fn ThemeModel::resolve_color(
  self : ThemeModel,
  color : ShapeColor,
) -> (Byte, Byte, Byte, Byte)? {
  match color {
    Rgb(r~, g~, b~, a~) => Some((r, g, b, a))
    ThemeScheme(slot~) =>
      match self.color(slot) {
        Some((r, g, b)) => Some((r, g, b, b'\xff'))
        None => None
      }
  }
}

///|
/// Immutable persistent presentation state backed by `PersistentSeq[SlideSlot]`.
/// Supports >256 slides without truncation and shares untouched slides in O(log S).
/// `pending_part_overrides` is keyed by lowercase normalized path while preserving canonical casing.
struct PresentationState {
  slides : @sequence.PersistentSeq[SlideSlot]
  theme : ThemeModel
  slide_width_emu : Int64
  slide_height_emu : Int64
  content_rev : @base.ContentRevision
  theme_rev : UInt64
  loaded_slide_ids : @immut_hashmap.HashMap[@base.NodeId, Bool]
  dirty_slide_ids : @immut_hashmap.HashMap[@base.NodeId, Bool]
  pending_part_overrides : @immut_hashmap.HashMap[String, (String, Bytes)]
  pending_part_content_types : @immut_hashmap.HashMap[String, (String, String)]
  pending_deleted_parts : @immut_hashmap.HashMap[String, Bool]
  pending_deleted_media : @immut_hashmap.HashMap[String, Bool]
  presentation_dirty : Bool
  signed : Bool
  last_changed_slide_ids : ReadOnlyArray[@base.NodeId]
}

///|
/// Construct a `PresentationState` from ordered slide slots and theme metadata.
/// Rejects duplicate `slide_id` values and negative slide dimensions.
pub fn PresentationState::new(
  slides~ : Array[SlideSlot],
  theme~ : ThemeModel,
  slide_width_emu~ : Int64 = 12192000L,
  slide_height_emu~ : Int64 = 6858000L,
  content_rev~ : @base.ContentRevision = @base.ContentRevision::new(0UL),
  theme_rev~ : UInt64 = 0UL,
  signed~ : Bool = false,
) -> PresentationState raise @base.CoreError {
  guard slide_width_emu > 0L && slide_height_emu > 0L else {
    raise @base.InvalidTarget(reason="slide dimensions must be positive")
  }
  let seen : Map[UInt64, Bool] = Map([])
  let entries : Array[@sequence.SeqEntry[SlideSlot]] = Array(
    capacity=slides.length(),
  )
  let mut loaded_slide_ids = @immut_hashmap.HashMap::empty()
  let mut dirty_slide_ids = @immut_hashmap.HashMap::empty()
  for slot in slides {
    let key = slot.slide_id.value()
    guard !seen.contains(key) else {
      raise @base.InvalidTarget(reason="duplicate slide NodeId: \{key}")
    }
    seen[key] = true
    if slot.loaded is Some(_) {
      loaded_slide_ids = loaded_slide_ids.insert(slot.slide_id, true)
    }
    if slot.dirty {
      dirty_slide_ids = dirty_slide_ids.insert(slot.slide_id, true)
    }
    let rev = match slot.loaded {
      Some(d) => d.revision + 1UL
      None => 1UL
    }
    entries.push(
      @sequence.SeqEntry::new(slot.slide_id, @base.NodeRev::new(rev), 1, slot),
    )
  }
  {
    slides: @sequence.PersistentSeq::from_array(entries),
    theme,
    slide_width_emu,
    slide_height_emu,
    content_rev,
    theme_rev,
    loaded_slide_ids,
    dirty_slide_ids,
    pending_part_overrides: @immut_hashmap.HashMap::empty(),
    pending_part_content_types: @immut_hashmap.HashMap::empty(),
    pending_deleted_parts: @immut_hashmap.HashMap::empty(),
    pending_deleted_media: @immut_hashmap.HashMap::empty(),
    presentation_dirty: false,
    signed,
    last_changed_slide_ids: ReadOnlyArray::from_array([]),
  }
}

///|
/// Return the underlying persistent slide sequence.
pub fn PresentationState::slides(
  self : PresentationState,
) -> @sequence.PersistentSeq[SlideSlot] {
  self.slides
}

///|
/// Return the total number of slides.
pub fn PresentationState::slide_count(self : PresentationState) -> Int32 {
  self.slides.length()
}

///|
/// Return all slide `NodeId` values in presentation order.
pub fn PresentationState::slide_ids(
  self : PresentationState,
) -> ReadOnlyArray[@base.NodeId] {
  let entries = self.slides.to_array()
  let ids : Array[@base.NodeId] = Array(capacity=entries.length())
  for entry in entries {
    ids.push(entry.id)
  }
  ReadOnlyArray::from_array(ids)
}

///|
/// Return the `SlideSlot` at 0-based `index`, if in bounds.
pub fn PresentationState::slide_at(
  self : PresentationState,
  index : Int32,
) -> SlideSlot? {
  match self.slides.get_by_rank(index) {
    Some(entry) => Some(entry.payload)
    None => None
  }
}

///|
/// Return the `SlideSlot` matching `slide_id`, if present.
pub fn PresentationState::slide_by_id(
  self : PresentationState,
  slide_id : @base.NodeId,
) -> SlideSlot? {
  match self.slides.get_by_id(slide_id) {
    Some(entry) => Some(entry.payload)
    None => None
  }
}

///|
/// Return the 0-based index of `slide_id`, if present.
pub fn PresentationState::locate_slide(
  self : PresentationState,
  slide_id : @base.NodeId,
) -> Int32? {
  self.slides.locate_by_id(slide_id)
}

///|
/// Return the current immutable `ThemeModel`.
pub fn PresentationState::theme(self : PresentationState) -> ThemeModel {
  self.theme
}

///|
/// Return slide width in EMU.
pub fn PresentationState::slide_width_emu(self : PresentationState) -> Int64 {
  self.slide_width_emu
}

///|
/// Return slide height in EMU.
pub fn PresentationState::slide_height_emu(self : PresentationState) -> Int64 {
  self.slide_height_emu
}

///|
/// Return the presentation content revision.
pub fn PresentationState::content_rev(
  self : PresentationState,
) -> @base.ContentRevision {
  self.content_rev
}

///|
/// Return the monotonic theme revision counter.
pub fn PresentationState::theme_rev(self : PresentationState) -> UInt64 {
  self.theme_rev
}

///|
/// Return whether the underlying OPC package is digitally signed.
pub fn PresentationState::is_signed(self : PresentationState) -> Bool {
  self.signed
}

///|
/// Return whether any slide is dirty relative to the opened source archive.
pub fn PresentationState::has_dirty_slides(self : PresentationState) -> Bool {
  !self.dirty_slide_ids.is_empty()
}

///|
/// Return the number of dirty slides in O(1).
pub fn PresentationState::dirty_slide_count(self : PresentationState) -> Int32 {
  self.dirty_slide_ids.length()
}

///|
/// Return loaded slide IDs sorted deterministically in O(#loaded_slides).
pub fn PresentationState::loaded_slide_ids(
  self : PresentationState,
) -> ReadOnlyArray[@base.NodeId] {
  let len = self.loaded_slide_ids.length()
  if len <= 0 {
    return ReadOnlyArray::from_array([])
  }
  let ids : Array[@base.NodeId] = Array(capacity=len)
  self.loaded_slide_ids.each((id, _) => ids.push(id))
  ids.sort()
  ReadOnlyArray::from_array(ids)
}

///|
/// Return dirty slide IDs sorted deterministically.
pub fn PresentationState::dirty_slide_ids(
  self : PresentationState,
) -> ReadOnlyArray[@base.NodeId] {
  let len = self.dirty_slide_ids.length()
  if len <= 0 {
    return ReadOnlyArray::from_array([])
  }
  let ids : Array[@base.NodeId] = Array(capacity=len)
  self.dirty_slide_ids.each((id, _) => ids.push(id))
  ids.sort()
  ReadOnlyArray::from_array(ids)
}

///|
/// Return whether any pending slide, theme, part override, or media deletion exists.
pub fn PresentationState::has_pending_changes(self : PresentationState) -> Bool {
  self.presentation_dirty ||
  !self.dirty_slide_ids.is_empty() ||
  self.theme.dirty ||
  !self.pending_part_overrides.is_empty() ||
  !self.pending_part_content_types.is_empty() ||
  !self.pending_deleted_parts.is_empty() ||
  !self.pending_deleted_media.is_empty()
}

///|
/// Return sorted `(canonical_part_path, bytes)` entries from `pending_part_overrides`.
pub fn PresentationState::pending_part_overrides(
  self : PresentationState,
) -> ReadOnlyArray[(String, Bytes)] {
  let len = self.pending_part_overrides.length()
  if len <= 0 {
    return ReadOnlyArray::from_array([])
  }
  let keys : Array[String] = Array(capacity=len)
  self.pending_part_overrides.each((k, _) => keys.push(k))
  keys.sort()
  let out : Array[(String, Bytes)] = Array(capacity=keys.length())
  for k in keys {
    if self.pending_part_overrides.get(k) is Some(entry) {
      out.push(entry)
    }
  }
  ReadOnlyArray::from_array(out)
}

///|
/// Look up a pending part override by part path (case-insensitive).
pub fn PresentationState::pending_part_override(
  self : PresentationState,
  part_path : String,
) -> Bytes? {
  match self.pending_part_overrides.get(part_path.to_lower()) {
    Some((_, bytes)) => Some(bytes)
    None => None
  }
}

///|
/// Return sorted media part paths marked for deletion on save.
pub fn PresentationState::pending_deleted_media(
  self : PresentationState,
) -> ReadOnlyArray[String] {
  let len = self.pending_deleted_media.length()
  if len <= 0 {
    return ReadOnlyArray::from_array([])
  }
  let paths : Array[String] = Array(capacity=len)
  self.pending_deleted_media.each((p, _) => paths.push(p))
  paths.sort()
  ReadOnlyArray::from_array(paths)
}

///|
/// Return whether `part_path` is marked for deletion on save.
pub fn PresentationState::is_media_deleted(
  self : PresentationState,
  part_path : String,
) -> Bool {
  self.pending_deleted_media.contains(part_path.to_lower())
}

///|
/// Return slide IDs changed by the transition that produced this state.
pub fn PresentationState::last_changed_slide_ids(
  self : PresentationState,
) -> ReadOnlyArray[@base.NodeId] {
  self.last_changed_slide_ids
}

///|
/// Return a new `PresentationState` with `updated` replacing its matching `SlideSlot`.
/// Leaves `self` completely unchanged (O(log S) persistent structural sharing).
pub fn PresentationState::replace_slide_slot(
  self : PresentationState,
  updated : SlideSlot,
  content_rev~ : @base.ContentRevision = self.content_rev,
  last_changed_slide_ids~ : ReadOnlyArray[@base.NodeId] = ReadOnlyArray::from_array([
      updated.slide_id,
    ],
  ),
) -> PresentationState raise @base.CoreError {
  guard self.slides.get_by_id(updated.slide_id) is Some(existing) else {
    raise @base.InvalidTarget(
      reason="slide not found: \{updated.slide_id.value()}",
    )
  }
  let next_rev = existing.rev.next()
  let next_slides = self.slides.update_by_id(
    updated.slide_id,
    next_rev,
    1,
    updated,
  )
  let next_loaded = match (existing.payload.loaded, updated.loaded) {
    (None, Some(_)) => self.loaded_slide_ids.insert(updated.slide_id, true)
    (Some(_), None) => self.loaded_slide_ids.remove(updated.slide_id)
    _ => self.loaded_slide_ids
  }
  let next_dirty = match (existing.payload.dirty, updated.dirty) {
    (false, true) => self.dirty_slide_ids.insert(updated.slide_id, true)
    (true, false) => self.dirty_slide_ids.remove(updated.slide_id)
    _ => self.dirty_slide_ids
  }
  {
    ..self,
    slides: next_slides,
    content_rev,
    loaded_slide_ids: next_loaded,
    dirty_slide_ids: next_dirty,
    last_changed_slide_ids,
  }
}

///|
/// Hydrate `slide_id` ONLY if it is currently unloaded, preserving dirty state and metadata.
pub fn PresentationState::hydrate_slide_if_unloaded(
  self : PresentationState,
  slide_id : @base.NodeId,
  data : SlideData,
  layout_part~ : String? = None,
  master_part~ : String? = None,
) -> PresentationState raise @base.CoreError {
  guard self.slides.get_by_id(slide_id) is Some(existing) else {
    raise @base.InvalidTarget(reason="slide not found: \{slide_id.value()}")
  }
  if existing.payload.loaded is Some(_) {
    return self
  }
  let resolved_layout = match layout_part {
    Some(p) => Some(p)
    None => existing.payload.layout_part
  }
  let resolved_master = match master_part {
    Some(p) => Some(p)
    None => existing.payload.master_part
  }
  let updated = existing.payload.with_loaded(
    data,
    layout_part=resolved_layout,
    master_part=resolved_master,
    dirty=existing.payload.dirty,
  )
  let next_slides = self.slides.update_by_id(slide_id, existing.rev, 1, updated)
  {
    ..self,
    slides: next_slides,
    loaded_slide_ids: self.loaded_slide_ids.insert(slide_id, true),
  }
}

///|
/// Return a new `PresentationState` with an updated `ThemeModel` and bumped `theme_rev`.
pub fn PresentationState::with_theme(
  self : PresentationState,
  theme : ThemeModel,
  content_rev~ : @base.ContentRevision,
  theme_rev~ : UInt64,
) -> PresentationState {
  {
    ..self,
    theme,
    content_rev,
    theme_rev,
    last_changed_slide_ids: ReadOnlyArray::from_array([]),
  }
}

///|
/// Return a new `PresentationState` with a staged surgical part override (case-insensitive key,
/// preserving canonical part path casing).
pub fn PresentationState::with_part_override(
  self : PresentationState,
  part_path : String,
  bytes : Bytes,
) -> PresentationState {
  let key = part_path.to_lower()
  let canonical = match self.pending_part_overrides.get(key) {
    Some((existing_path, _)) => existing_path
    None => part_path
  }
  {
    ..self,
    pending_part_overrides: self.pending_part_overrides.insert(
      key,
      (canonical, bytes),
    ),
  }
}

///|
/// Return a new `PresentationState` recording a media part for deletion on save.
pub fn PresentationState::with_deleted_media(
  self : PresentationState,
  part_path : String,
) -> PresentationState {
  let key = part_path.to_lower()
  if self.pending_deleted_media.contains(key) {
    return self
  }
  {
    ..self,
    pending_deleted_media: self.pending_deleted_media.insert(key, true),
  }
}

///|
/// Return a new `PresentationState` with one or more chart slide updates, all patched chart XML
/// overrides, and the shared embedded `.xlsx` bytes staged atomically in a single snapshot.
pub fn PresentationState::with_embedded_chart_updates(
  self : PresentationState,
  updated_slots : ReadOnlyArray[SlideSlot],
  chart_overrides : ReadOnlyArray[(String, Bytes)],
  embedded_xlsx_part : String,
  embedded_xlsx_bytes : Bytes,
  content_rev~ : @base.ContentRevision,
) -> PresentationState raise @base.CoreError {
  let changed_ids : Array[@base.NodeId] = Array(capacity=updated_slots.length())
  for slot in updated_slots {
    changed_ids.push(slot.slide_id)
  }
  let changed_ro = ReadOnlyArray::from_array(changed_ids)
  let mut next = self
  for slot in updated_slots {
    next = next.replace_slide_slot(
      slot,
      content_rev~,
      last_changed_slide_ids=changed_ro,
    )
  }
  for pair in chart_overrides {
    next = next.with_part_override(pair.0, pair.1)
  }
  next.with_part_override(embedded_xlsx_part, embedded_xlsx_bytes)
}

///|
/// Return whether any slide slot in this state is still unloaded in O(1).
pub fn PresentationState::has_unloaded_slides(self : PresentationState) -> Bool {
  self.loaded_slide_ids.length() < self.slides.length()
}

///|
/// Return all slide slots in presentation order.
pub fn PresentationState::to_array(
  self : PresentationState,
) -> ReadOnlyArray[SlideSlot] {
  let entries = self.slides.to_array()
  let out : Array[SlideSlot] = Array(capacity=entries.length())
  for entry in entries {
    out.push(entry.payload)
  }
  ReadOnlyArray::from_array(out)
}
