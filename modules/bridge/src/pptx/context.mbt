///|
let session_handlers : Map[
  String,
  (Context, @model.Session, Json) -> Json raise @failure.Failure,
] = {
  let handlers = edit_handlers.copy()
  for
    domain in [
      view_handlers, gesture_handlers, show_handlers, import_handlers, search_handlers,
      p26_p28_handlers, p31_p35_handlers, p36_handlers, p43_object_handlers,
    ] {
    for name, handler in domain {
      handlers[name] = handler
    }
  }
  handlers
}

///|
struct Context {
  recovery : @common.RecoveryCursor
  font_pull : @common.FontPullState
  probe : @layout.TextProbe
  output : @common.OutputBytes
  mut inputs : @common.InputBytes
  outlines : @common.OutlineDelta
  domains : @common.DomainDelta
  mut pptx : @sdk_host.PptxHost?
  mut ranged : RangeInput?
  mut stream : @archive.StreamWriter?
  mut closed : Bool
  images : @layout.Images
  preview_images : @layout.Images
  mut image_batch : Array[String]?
  candidates : @common.CandidateCache
  templates : Map[String, @model.PptxTemplatePlan]
  template_order : Array[String]
  mut next_template_id : Int32
  diffs : Map[String, @model.PptxDiffSession]
  diff_order : Array[String]
  mut next_diff_id : Int32
}

///|
pub fn new_context() -> Context {
  {
    recovery: @common.RecoveryCursor::new(),
    font_pull: @common.FontPullState::new(),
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
    candidates: @common.CandidateCache::new(),
    templates: Map([]),
    template_order: [],
    next_template_id: 1,
    diffs: Map([]),
    diff_order: [],
    next_diff_id: 1,
  }
}

///|
fn dispatch_pptx(
  context : Context,
  operation : String,
  request : Json,
) -> Json raise @failure.Failure {
  if @common.is_recovery_step(operation) {
    guard context.pptx is Some(host) else {
      @failure.reject("session-required", "Open a document before recovery")
    }
    return context.recovery.step(operation, request, host.revision())
  }
  if lifecycle_handlers.get(operation) is Some(handler) {
    return context.domains.presentation(
      context.outlines.drawing(handler(context, request)),
    )
  }
  guard context.pptx is Some(host) else {
    @failure.reject("session-required", "Open a PPTX presentation first")
  }
  let session = host.model()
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
      | "queryPptx"
      | "pptxPinnedImages"
      | "pptxPageGeometryIndex"
      | "compilePptxTemplate"
      | "generatePptxTemplate"
      | "comparePptx"
      | "getPptxDiffPage"
      | "closePptxDiff" => ()
      _ => context.image_batch = None
    }
    return context.domains.presentation(context.outlines.drawing(value))
  }
  @failure.reject("invalid-operation", "Unknown PPTX operation")
}

///|
fn current_revision(context : Context) -> Int32 {
  match context.pptx {
    Some(host) => host.revision() catch { _ => -1 }
    None => -1
  }
}

///|
fn execute_business(
  context : Context,
  operation : String,
  request : Json,
  inputs : @common.InputBytes,
) -> (String, Bool, Bool) {
  let previous = context.inputs
  context.inputs = inputs
  defer {
    context.inputs = previous
  }
  let rev_before = current_revision(context)
  try {
    let value = dispatch_pptx(context, operation, request)
    let rev_after = current_revision(context)
    (response(() => value), rev_after != rev_before, false)
  } catch {
    @failure.Failure(code~, ..) as error => {
      let rev_after = current_revision(context)
      let committed = rev_after != rev_before
      if !committed {
        context.output.clear()
      }
      (response(() => raise error), committed, code == "missing-font")
    }
  }
}

///|
pub fn call(
  context : Context,
  input : String,
  inputs~ : @common.InputBytes? = None,
) -> String {
  let previous = context.inputs
  let active_inputs = match inputs {
    Some(value) => {
      context.inputs = value
      value
    }
    None => previous
  }
  defer {
    context.inputs = previous
  }
  if context.closed {
    return response(() => @failure.reject("closed-session", "Session is closed"))
  }
  let request = parse_request(input) catch {
    @failure.Failure(..) as error => return response(() => raise error)
  }
  let command : @common.OperationRequest = @common.request(request) catch {
    @failure.Failure(..) as error => return response(() => raise error)
  }
  let operation = command.operation
  if @common.preserves_output_on_font_control(operation) {
    return response(() => {
      context.font_pull.handle_control(
        context.probe,
        active_inputs,
        operation,
        request,
        () => {
          if context.pptx is Some(host) {
            host.model().invalidate_geometry() catch {
              _ => ()
            }
          }
        },
      )
    })
  }
  if operation == "resumeFontOperation" {
    return context.font_pull.resume_op(
      context.probe,
      request,
      () => context.output.clear(),
      (req, saved_inputs) => {
        let cmd : @common.OperationRequest = @common.request(req) catch {
          @failure.Failure(..) as error =>
            return (response(() => raise error), false, false)
        }
        execute_business(context, cmd.operation, req, saved_inputs)
      },
      () => {
        let (wire, _, missing_font) = execute_business(
          context,
          "queryPptx",
          { "operation": "queryPptx" },
          @common.abi_new_inputs(),
        )
        (wire, missing_font)
      },
    )
  }
  context.output.clear()
  context.probe.clear_pending_requests()
  let (wire, committed, missing_font) = execute_business(
    context, operation, request, active_inputs,
  )
  if !context.probe.pending_requests.is_empty() &&
    !@common.is_retryable_host_suspension(wire) {
    let saved = if committed && !missing_font { Some(wire) } else { None }
    return context.font_pull.capture_pending(
      context.probe,
      request,
      active_inputs,
      committed~,
      saved,
      () => context.output.clear(),
    )
  }
  wire
}

///|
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
    if context.pptx is Some(host) {
      host.model().invalidate_geometry()
    }
    { "font": index }
  })
}

///|
pub fn close(context : Context) -> Unit {
  if context.closed {
    return
  }
  context.closed = true
  context.output.clear()
  context.outlines.clear()
  context.domains.clear()
  context.font_pull.close(context.probe)
  context.probe.close()
  if context.pptx is Some(host) {
    host.close()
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
  context.candidates.clear()
  context.templates.clear()
  context.template_order.clear()
  context.diffs.clear()
  context.diff_order.clear()
}

///|
pub fn take_output(context : Context, slot : Int32) -> Bytes? {
  context.output.take(slot)
}
