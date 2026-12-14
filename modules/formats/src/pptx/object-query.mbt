///|
priv struct QueryNullable[T] {
  value : T?
}

///|
impl[T : ToJson] ToJson for QueryNullable[T] with fn to_json(self) {
  nullable_json(self.value)
}

///|
#derive(ToJson)
priv struct QueryPicture {
  mode : String
  modeReason : String
  opacity : Double
  opacityReason : String
  left : Double
  top : Double
  right : Double
  bottom : Double
  replaceReason : String
  cropReason : String
  recolor : Array[PictureRecolor]
}

///|
#derive(ToJson)
priv struct QueryAppearance {
  imageFill : QueryNullable[String]
  imageFillReason : String
  imageFillModeReason : String
  imageFillMode : QueryNullable[String]
  gradient : QueryNullable[BackgroundFill]
  fillOpacity : Double
  strokeOpacity : Double
  fillOpacityReason : String
  strokeOpacityReason : String
  fill : QueryNullable[String]
  stroke : QueryNullable[String]
  width : Double
  dash : String
  dashPattern : Array[Double]?
  dashReason : String
  cap : String
  join : String
  miterLimit : Double
  penReason : String
  headEnd : LineEnd
  tailEnd : LineEnd
  lineEndReason : String
  reason : String
}

///|
#derive(ToJson)
priv struct QueryTextFrame {
  left : Double
  top : Double
  right : Double
  bottom : Double
  anchor : String
  wrap : Bool
  fit : String
  columns : Int32
  columnGap : Double
  rtlColumns : Bool
  direction : String
  rotation : Double
  upright : Bool
  reason : String
}

///|
#derive(ToJson)
priv struct QueryObject {
  id : String
  parent : String
  name : String
  kind : String
  hidden : Bool
  visibilityReason : String
  canvasSelectable : Bool
  chart : Json
  diagram : Json
  effects : Json
  media : Json
  text : String
  equations : Array[Json]
  readOnlyReason : String
  textReadOnlyReason : String
  deleteReason : String
  duplicateReason : String
  rotateReason : String
  arrangeReason : String
  transformReason : String
  tableFillReason : String
  chartFillReason : String
  mediaFillReason : String
  chartDataReason : String
  chartWorkbookReason : String
  hyperlink : Json
  shapeAdjustments : Json
  shapeTypeReason : String
  connector : Json
  connectionSiteCount : Int32
  placeholder : Json
  imageInsets : Array[Double]
  imageInsetsReason : String
  imageTile : QueryNullable[QueryImageTile]
  imageRotatesWithShape : QueryNullable[Bool]
  picture : QueryPicture
  appearance : QueryAppearance
  textFrame : QueryTextFrame
  geometry : QueryNullable[Geometry]
}

///|
priv struct ObjectQueries {
  slide : Slide
  source : Slide
  main : Tree
  links : ReadOnlyArray[@opc.Relationship]
  parts : Map[String, @xml.Document]
  selected : Array[String]
  deletion_reason : String
  visibility_reason : String
  items : Array[Json]
}

///|
fn Session::query_objects(
  self : Session,
  slide : Slide,
  objects : Array[Object],
  links : ReadOnlyArray[@opc.Relationship],
  deletion_reason : String,
  visibility_reason : String,
  compact : Bool,
) -> Array[Json] raise @failure.Failure {
  if objects.is_empty() {
    return []
  }
  let source = self.source_slide(slide.tree.part)
  let previous = self.object_queries.filter(cache => {
    !compact &&
    physical_equal(cache.main, self.main) &&
    physical_equal(cache.links, links) &&
    same_part_values(cache.parts, self.parts) &&
    cache.selected == self.selection.objects &&
    cache.deletion_reason == deletion_reason &&
    cache.visibility_reason == visibility_reason
  })
  if previous is Some(cache) &&
    physical_equal(cache.slide, slide) &&
    physical_equal(cache.source, source) {
    return cache.items
  }
  let retained = previous.filter(cache => {
    physical_equal(slide, source) &&
    physical_equal(cache.slide, cache.source) &&
    cache.slide.tree.part == slide.tree.part &&
    cache.slide.read_only == slide.read_only &&
    !slide.reused_objects.is_empty() &&
    slide.tree.document.nodes()[0].name == "sld" &&
    slide.index_objects().connectors.is_empty() &&
    cache.slide.index_objects().connectors.is_empty() &&
    slide.tree.shape_references().is_empty() &&
    cache.slide.tree.shape_references().is_empty()
  })
  let groups = Map([])
  let items = objects.map(object => {
    if retained is Some(cache) &&
      object.source.tree.part == slide.tree.part &&
      slide.reused_objects.get(object.source.node.id) is Some(old) &&
      cache.slide.index_objects().positions.get(object.id) is Some(index) &&
      physical_equal(old, cache.slide.objects[index]) {
      return cache.items[index]
    }
    Json(
      self.query_object(
        object, links, deletion_reason, visibility_reason, groups,
      ),
    )
  })
  if !compact {
    self.object_queries = Some({
      slide,
      source,
      main: self.main,
      links,
      parts: self.parts,
      selected: self.selection.objects,
      deletion_reason,
      visibility_reason,
      items,
    })
  }
  items
}

///|
fn Session::query_object(
  self : Session,
  object : Object,
  links : ReadOnlyArray[@opc.Relationship],
  deletion_reason : String,
  visibility_page_reason : String,
  visibility_groups : Map[Int32, String],
) -> QueryObject raise @failure.Failure {
  let mode = if object.tile is Some(_) { "tile" } else { "stretch" }
  let image = if object.kind == "shape" { object.image } else { None }
  let body = object.body
  {
    id: object.id,
    parent: object.parent,
    name: object.name,
    kind: object.kind,
    hidden: object.hidden,
    visibilityReason: object_visibility_reason(
      object,
      self.selection.slide,
      visibility_page_reason,
      groups=visibility_groups,
    ),
    canvasSelectable: object.is_canvas_target(),
    chart: object.chart.map(chart => chart.data.query()).unwrap_or(Json::null()),
    diagram: self.diagram_query(object, links),
    effects: self.graphic_effect_query(object),
    media: object.media_query(),
    text: object.accessible_text(),
    equations: self.math_items(object),
    readOnlyReason: object.read_only,
    textReadOnlyReason: object.text_selection_reason(),
    deleteReason: if self.selection.objects.contains(object.id) &&
      !deletion_reason.is_empty() {
      deletion_reason
    } else {
      self.object_edit_reason(object, "delete")
    },
    duplicateReason: self.object_edit_reason(object, "duplicate"),
    rotateReason: self.object_edit_reason(object, "rotate"),
    arrangeReason: self.object_edit_reason(object, "arrange"),
    transformReason: self.object_edit_reason(
      object,
      "transform",
      partial_transform=true,
    ),
    tableFillReason: self.table_fill_reason(object),
    chartFillReason: self.chart_fill_reason(object),
    mediaFillReason: self.media_fill_reason(object),
    chartDataReason: self.chart_data_reason(object),
    chartWorkbookReason: self.chart_workbook_reason(object),
    hyperlink: self.hyperlink_query(object, links),
    shapeAdjustments: self.shape_adjustments(object),
    shapeTypeReason: self.shape_type_reason(object),
    connector: self.connector_query(object),
    connectionSiteCount: object.connection_site_count(),
    placeholder: self.placeholder_query(object),
    imageInsets: object.insets,
    imageInsetsReason: self.image_insets_reason(object),
    imageTile: { value: object.tile.map(tile => tile.query()), },
    imageRotatesWithShape: {
      value: if (object.kind == "image" || object.kind == "shape") &&
        object.image is Some(_) &&
        object.metafile is None &&
        object.geometry is Some(_) &&
        object.diagnostic.is_empty() {
        Some(object.image_rotates_with_shape())
      } else {
        None
      },
    },
    picture: {
      mode,
      modeReason: self.image_mode_reason(object),
      opacity: object.opacity,
      opacityReason: self.opacity_reason(object),
      left: object.crop[0],
      top: object.crop[1],
      right: object.crop[2],
      bottom: object.crop[3],
      replaceReason: self.image_replacement_reason(object),
      cropReason: self.image_reason(object, true),
      recolor: if object.kind == "image" {
        object.image.map(raster_effects).unwrap_or([])
      } else {
        []
      },
    },
    appearance: {
      imageFill: { value: image, },
      imageFillReason: self.image_fill_reason(object),
      imageFillModeReason: if image is Some(_) &&
        object.local_image_fill() is None {
        local_image_fill_required
      } else {
        ""
      },
      imageFillMode: { value: image.map(_ => mode), },
      gradient: { value: object.gradient, },
      fillOpacity: object.fill_alpha,
      strokeOpacity: object.stroke_alpha,
      fillOpacityReason: self.paint_opacity_reason(object, false),
      strokeOpacityReason: self.paint_opacity_reason(object, true),
      fill: {
        value: if object.fill.is_empty() {
          None
        } else {
          Some(object.fill)
        },
      },
      stroke: {
        value: if object.stroke.is_empty() {
          None
        } else {
          Some(object.stroke)
        },
      },
      width: object.line_width,
      dash: object.dash.label(),
      dashPattern: if object.dash is Custom(_) {
        Some(object.dash.pattern())
      } else {
        None
      },
      dashReason: self.dash_reason(object),
      cap: object.cap,
      join: object.join,
      miterLimit: object.miter,
      penReason: self.pen_reason(object),
      headEnd: object.ends.0,
      tailEnd: object.ends.1,
      lineEndReason: self.line_end_reason(object),
      reason: self.paint_reason(object),
    },
    textFrame: {
      left: body.left,
      top: body.top,
      right: body.right,
      bottom: body.bottom,
      anchor: body.anchor,
      wrap: body.wrap,
      fit: body.fit,
      columns: body.columns,
      columnGap: body.columnGap,
      rtlColumns: body.rtlColumns,
      direction: body.direction,
      rotation: body.rotation,
      upright: body.upright,
      reason: self.text_frame_reason(object),
    },
    geometry: { value: object.geometry, },
  }
}
