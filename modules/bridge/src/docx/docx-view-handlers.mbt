///|
#derive(@json.FromJson)
priv struct LayoutRequest {
  profile : Map[String, String]
  prepareImages : Bool?
  encodedImages : Bool?
  unavailableImages : Array[String]?
  selectionView : SelectionViewRequest?
  viewPage : @common.RequestInt?
  reuseLayoutId : @common.RequestInt?
}

///|
#derive(ToJson)
priv struct LayoutResponse {
  id : Int32
  revision : Int32
  shapedParagraphs : Int32
  reusedParagraphs : Int32
  reflowedPages : Int32
  reusedPages : Int32
  profile : Map[String, String]
  sceneSlot : Int32
  images : Array[String]
  semantics : Json
  comments : Json
  diagnostics : Array[String]
  outlines : Array[@layout.Outline]
  fonts : Array[@layout.FontInfo]
}

///|
#derive(@json.FromJson)
priv struct HitRequest {
  page : @common.RequestInt
}

///|
#derive(@json.FromJson(fields(extend_flag(rename="extend"))))
priv struct NavigateRequest {
  revision : @common.RequestInt
  direction : String
  extend_flag : Bool
  selectionView : Bool?
}

///|
#derive(@json.FromJson)
priv struct ImageKeyRequest {
  key : String
}

///|
#derive(@json.FromJson)
priv struct ImageSourceRequest {
  key : String
  header : Bool?
}

///|
#derive(@json.FromJson)
priv struct ImageRequest {
  key : String
  width : @common.RequestInt
  height : @common.RequestInt
  bytes : @common.RequestInt
  preserveLayout : Bool?
}

///|
#derive(@json.FromJson)
priv struct PdfLayoutRequest {
  layoutId : @common.RequestInt?
}

///|
#derive(@json.FromJson)
priv struct PdfOutputRequest {
  outputBytes : @common.RequestInt
}

///|
#derive(@json.FromJson)
priv struct MarkupOutputRequest {
  revision : @common.RequestInt
  format : String
  outputBytes : @common.RequestInt
}

///|
fn Context::layout_document(
  self : Context,
  session : @model.Session,
  input : Json,
) -> Json raise @failure.Failure {
  guard input is { "profile": Object(fields), .. } && fields.length() <= 64 else {
    @failure.reject("invalid-operation", "Explicit font profile is required")
  }
  let command : LayoutRequest = @common.request(input)
  let flow = session.flow(retain_text=true)
  if command.unavailableImages is Some(unavailable) {
    let keys = Set::from_array(self.docx_image_keys(session, flow))
    for key in unavailable {
      if keys.contains(key) {
        self.images.add_unavailable(key)
      }
    }
  }
  if command.prepareImages.unwrap_or(false) {
    let keys = self.docx_image_keys(session, flow)
    self.images.retain(keys)
    let missing = keys.filter(key => {
      try self.images.get(key) catch {
        @failure.Failure(code="missing-image", ..) => {
          let source = if command.encodedImages.unwrap_or(false) {
            session.image_bytes(key) catch {
              _ => b""
            }
          } else {
            b""
          }
          if !source.is_empty() &&
            self.images.add_source(key, source) is Some(_) {
            false
          } else {
            !session.prepare_image(key, self.images)
          }
        }
        error => raise error
      } noraise {
        _ => false
      }
    })
    if !missing.is_empty() {
      return { "missingImages": missing }
    }
  }
  let result = if command.reuseLayoutId is Some(id) {
    guard id.value == self.layout_id &&
      self.layout is Some(layout) &&
      layout.revision == flow.revision &&
      layout.profile == command.profile else {
      @failure.reject(
        "stale-layout", "View requires the current displayed layout",
      )
    }
    layout
  } else {
    self.layout = None
    @layout.paginate(
      self.probe,
      flow,
      command.profile,
      self.images,
      source_versions=true,
      share_geometry=true,
    )
  }
  let mut view_caret = None
  let window = command.viewPage.map(view => {
    let page = view.value.max(0).min(result.pages.length() - 1)
    let window = Set([page])
    if command.selectionView is Some(view) {
      guard view.revision.value == result.revision else {
        @failure.reject(
          "stale-layout", "Selection view requires the current layout revision",
        )
      }
      let focus = view.selection.selection().focus
      session.check_position(focus)
      let caret = result.caret(
        focus.paragraph,
        focus.offset,
        focus.affinity,
        bidi_level?=focus.bidiLevel,
        frame_start?=focus.frameStart,
      )
      view_caret = Some(caret)
      window.insert(caret.page)
    }
    window
  })
  let positioned = session.page_positioned(result, self.probe, window~)
  self.layout = Some(result)
  if command.reuseLayoutId is None {
    self.layout_id += 1
  }
  let semantics = result.semantic_json(self.semantic_pages)
  let response : LayoutResponse = {
    id: self.layout_id,
    revision: result.revision,
    shapedParagraphs: result.shapedParagraphs,
    reusedParagraphs: result.reusedParagraphs,
    reflowedPages: result.reflowedPages,
    reusedPages: result.reusedPages,
    profile: result.profile,
    sceneSlot: self.output.add(
      @layout.flat_scene(
        positioned.drawing(
          self.images,
          stroke_raster=FractionalStroke,
          share_empty=window is Some(_),
        ),
        wide=true,
      ),
    ),
    images: positioned.drawing_images(self.images),
    semantics: Json::array(semantics),
    comments: session.comment_overlays(result),
    diagnostics: result.diagnostics,
    outlines: self.probe.outline_resources(),
    fonts: positioned.fonts,
  }
  let encoded = ToJson::to_json(response)
  if encoded is Object(fields) {
    if window is Some(window) {
      fields["paintedPages"] = Json(window.to_array())
    }
    if command.selectionView is Some(view) {
      fields["selectionView"] = self.selection_view(
        session,
        result,
        view.revision.value,
        view.selection.selection(),
        view.formatTable,
        view.describeText,
        view_caret?,
      )
    }
    self.semantic_pages = Some((result.pages, result.running, semantics))
    if window is Some(_) {
      self.domains.indexed(fields, "semantics", "docx-semantic-pages")
    }
  }
  encoded
}

///|
let view_handlers : Map[
  String,
  (Context, @model.Session, Json) -> Json raise @failure.Failure,
] = {
  "flow": (context, session, _input) => context.docx_flow(session),
  "layout": (context, session, input) => context.layout_document(session, input),
  "docxSelectionView": (context, session, input) => {
    let layout = context.current_layout(input)
    let view : SelectionViewRequest = @common.request(input)
    context.selection_view(
      session,
      layout,
      view.revision.value,
      view.selection.selection(),
      view.formatTable,
      view.describeText,
    )
  },
  "hitTest": (context, session, input) => {
    let layout = context.current_layout(input)
    guard input is { "x": Number(x, ..), "y": Number(y, ..), .. } else {
      @failure.reject("invalid-position", "Hit coordinates are required")
    }
    let command : HitRequest = @common.request(input)
    ToJson::to_json(
      context.hit_result(session, layout.hit_test(command.page.value, x, y)),
    )
  },
  "caret": (context, session, input) => {
    let layout = context.current_layout(input)
    guard input is { "position": position, .. } else {
      @failure.reject("invalid-position", "Caret position is required")
    }
    let position = field_position(position)
    ToJson::to_json(context.selection_caret(session, layout, position))
  },
  "navigateDocx": (context, session, input) => {
    let layout = context.current_layout(input)
    let command : NavigateRequest = @common.request(input)
    let result = session.navigate(
      command.revision.value,
      layout,
      context.layout_id,
      command.direction,
      extend_selection=command.extend_flag,
    )
    let state = Json(result.state)
    if command.selectionView == Some(true) && state is Object(fields) {
      fields["selectionView"] = context.selection_view(
        session,
        layout,
        command.revision.value,
        result.selection,
        false,
        true,
        cached_formatting?=result.state.formatting.filter(
          @model.FormattingQuery::has_table,
        ),
      )
    }
    { "state": state, "caret": context.hit_result(session, result.hit) }
  },
  "selectionGeometry": (context, session, input) => {
    let layout = context.current_layout(input)
    let selection = field_selection(input)
    ToJson::to_json(context.selection_geometry(session, layout, selection))
  },
  "imagePixels": (context, _session, input) => {
    let command : ImageKeyRequest = @common.request(input)
    guard context.images.get_by_identity(command.key) is Some(image) else {
      @failure.reject("missing-image", "Unknown prepared image identity")
    }
    {
      "width": image.width,
      "height": image.height,
      "bytes": context.output.add(image.rgba),
    }
  },
  "drawingImage": (context, session, input) => {
    let command : ImageKeyRequest = @common.request(input)
    guard context.images.source_key(command.key) is Some(key) else {
      @failure.reject("missing-image", "Unknown prepared image identity")
    }
    let image = context.images.get(key)
    if image.rgba.is_empty() {
      @common.image_response(context.output, session.image_bytes(key), None)
    } else {
      @common.image_response(context.output, b"", Some(image))
    }
  },
  "imageBytes": (context, session, input) => {
    let command : ImageSourceRequest = @common.request(input)
    let source = session.image_bytes(command.key)
    if command.header.unwrap_or(false) {
      @common.image_response(context.output, source, None)
    } else {
      { "bytes": context.output.add(source) }
    }
  },
  "image": (context, _session, input) => {
    let command : ImageRequest = @common.request(input)
    context.images.add(
      command.key,
      command.width.value,
      command.height.value,
      context.inputs.read(command.bytes, @layout.ImageBytes),
    )
    if !command.preserveLayout.unwrap_or(false) {
      context.layout = None
    }
    { "key": context.images.get(command.key).identity }
  },
  "exportPdf": (context, session, input) => {
    session.check_idle()
    let command : PdfLayoutRequest = @common.request(input)
    if command.layoutId is Some(id) {
      guard id.value == context.layout_id else {
        @failure.reject(
          "stale-layout", "PDF export requires the displayed layout",
        )
      }
    }
    guard context.layout is Some(layout) else {
      @failure.reject(
        "layout-required", "Create a current layout before PDF export",
      )
    }
    let output : PdfOutputRequest = @common.request(input)
    let positioned = session.page_positioned(layout, context.probe)
    for page in positioned.pages {
      for primitive in page.primitives {
        if primitive is Image(image, _) &&
          context.images.get(image.key).rgba.is_empty() {
          @failure.reject(
            "missing-image",
            "PDF export requires image pixels",
            part=image.key,
          )
        }
      }
    }
    {
      "bytes": context.output.add(
        @pdf.write(
          { ..positioned, links: session.page_links(layout), },
          context.probe,
          context.images,
          output.outputBytes.value,
          image_smoothing=false,
        ),
      ),
    }
  },
  "exportDocxMarkup": (context, session, input) => {
    let command : MarkupOutputRequest = @common.request(input)
    {
      "bytes": context.output.add(
        session.export_markup(
          command.revision.value,
          command.format,
          command.outputBytes.value,
          layout?=context.layout,
        ),
      ),
    }
  },
}
