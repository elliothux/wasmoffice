///|
#derive(ToJson)
priv struct PptxInputLimits {
  fontBytes : Int32
  exportBytes : Int32
  textFragmentUnits : Int32
  objectFragmentUnits : Int32
  importBytes : Int32
  imageBytes : Int32
  mediaBytes : Int32
  rgbaBytes : Int32
  showInkBatchPoints : Int32
}

///|
let session_handlers : Map[
  String,
  (Context, @model.Session, Json) -> Json raise @failure.Failure,
] = {
  let handlers = edit_handlers.copy()
  for
    domain in [
      view_handlers, gesture_handlers, show_handlers, import_handlers, search_handlers,
    ] {
    for name, handler in domain {
      handlers[name] = handler
    }
  }
  handlers
}

///|
pub struct Context {
  recovery : @common.RecoveryCursor
  probe : @layout.TextProbe
  output : @common.OutputBytes
  mut inputs : @common.InputBytes
  outlines : @common.OutlineDelta
  domains : @common.DomainDelta
  mut pptx : @model.Session?
  priv mut ranged : RangeInput?
  priv mut stream : @archive.StreamWriter?
  mut closed : Bool
  images : @layout.Images
  preview_images : @layout.Images
  priv mut image_batch : Array[String]?
}

///|
#export_name("pptx_new")
pub fn new_context() -> Context {
  {
    recovery: @common.RecoveryCursor::new(),
    probe: @layout.TextProbe::new(),
    output: @common.OutputBytes::new(),
    inputs: @common.abi_new_inputs(),
    outlines: @common.OutlineDelta::new(),
    domains: @common.DomainDelta::new(),
    pptx: None,
    ranged: None,
    stream: None,
    closed: false,
    images: @layout.Images::new(cache_bytes=67_108_864),
    preview_images: @layout.Images::new(),
    image_batch: None,
  }
}

///|
pub fn call(
  context : Context,
  input : String,
  inputs~ : @common.InputBytes? = None,
) -> String {
  let previous = context.inputs
  if inputs is Some(inputs) {
    context.inputs = inputs
  }
  defer {
    context.inputs = previous
  }
  context.output.clear()
  response(() => {
    errdefer context.output.clear()
    guard !context.closed else {
      @failure.reject("closed-session", "Session is closed")
    }
    let request = parse_request(input)
    let command : @common.OperationRequest = @common.request(request)
    let operation = command.operation
    if @common.is_recovery_step(operation) {
      guard context.pptx is Some(session) else {
        @failure.reject("session-required", "Open a document before recovery")
      }
      let point = context.recovery.step(
        operation,
        request,
        session.current_revision(),
      )
      return point
    }
    if lifecycle_handlers.get(operation) is Some(handler) {
      return context.domains.presentation(
        context.outlines.drawing(handler(context, request)),
      )
    }
    guard context.pptx is Some(session) else {
      @failure.reject("session-required", "Open a PPTX presentation first")
    }
    if session_handlers.get(operation) is Some(handler) {
      let value = try {
        if context.ranged is Some(_) && request is { "deferQuery": True, .. } {
          session.edit_without_query(() => handler(context, session, request))
        } else {
          handler(context, session, request)
        }
      } catch {
        @failure.Failure(..) as error => {
          if context.ranged is Some(ranged) {
            ranged.ranges.require_ranges()
            ranged.cancel()
          }
          raise error
        }
      }
      if context.ranged is Some(ranged) {
        ranged.ranges.clear()
      }
      match operation {
        "imageKeysPptx"
        | "imageKeysShowPptx"
        | "prepareImagePptx"
        | "imagePptx"
        | "previewKeysPptx"
        | "previewPptx"
        | "previewShapeAdjustmentPptx"
        | "previewPointerPptx"
        | "queryPptx" => ()
        _ => context.image_batch = None
      }
      return context.domains.presentation(context.outlines.drawing(value))
    }
    @failure.reject("invalid-operation", "Unknown PPTX operation")
  })
}

///|
#export_name("pptx_add_font")
pub fn add_font(
  context : Context,
  input : FixedArray[Byte],
  identity : String,
) -> String {
  response(() => {
    guard !context.closed else {
      @failure.reject("closed-session", "Session is closed")
    }
    let index = context.probe.add_font(
      input.unsafe_reinterpret_as_bytes(),
      identity,
    )
    if context.pptx is Some(session) {
      session.invalidate_geometry()
    }
    { "font": index }
  })
}

///|
#export_name("pptx_close")
pub fn close(context : Context) -> Unit {
  if context.closed {
    return
  }
  context.closed = true
  context.output.clear()
  context.outlines.clear()
  context.domains.clear()
  context.probe.close()
  if context.pptx is Some(session) {
    session.close()
  }
  context.pptx = None
  if context.ranged is Some(ranged) {
    ranged.close()
  }
  context.ranged = None
  if context.stream is Some(writer) {
    writer.cancel()
  }
  context.stream = None
  context.images.clear()
  context.preview_images.clear()
  context.image_batch = None
}

///|
#export_name("pptx_output")
pub fn take_output(context : Context, slot : Int32) -> Bytes? {
  context.output.take(slot)
}
