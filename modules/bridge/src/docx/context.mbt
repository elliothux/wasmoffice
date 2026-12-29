///|
let session_handlers : Map[
  String,
  (Context, @model.Session, Json) -> Json raise @failure.Failure,
] = {
  let handlers = input_handlers.copy()
  for
    domain in [
      view_handlers, clipboard_handlers, search_handlers, format_handlers, page_handlers,
      domain_handlers, note_handlers, p26_p28_handlers, p31_p35_handlers, p36_handlers,
      p40_handlers, p43_object_handlers,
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
  mut docx : @sdk_host.DocxHost?
  mut ranged : DocxRange?
  mut stream : @archive.StreamWriter?
  mut closed : Bool
  images : @layout.Images
  mut layout_id : Int32
  mut layout_font_epoch : Int32
  mut layout : @layout.Layout?
  mut semantic_pages : (
    Array[@layout.PageFrame],
    Array[@layout.PageFrame],
    Array[Json],
  )?
  candidates : @common.CandidateCache
  templates : Array[(String, @model.DocxTemplatePlan)]
  mut next_template_id : Int32
  diffs : Array[@model.DocxDiffSession]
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
    docx: None,
    ranged: None,
    stream: None,
    closed: false,
    images: @layout.Images::new(),
    layout_id: 0,
    layout_font_epoch: 0,
    layout: None,
    semantic_pages: None,
    candidates: @common.CandidateCache::new(),
    templates: [],
    next_template_id: 1,
    diffs: [],
    next_diff_id: 1,
  }
}

///|
fn current_revision(context : Context) -> Int32 {
  match context.docx {
    Some(host) => host.revision() catch { _ => -1 }
    None => -1
  }
}

///|
fn execute_business(
  context : Context,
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
    let value = context.outlines.drawing(context.dispatch(request))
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
        () => context.layout = None,
      )
    })
  }
  if operation == "resumeFontOperation" {
    return context.font_pull.resume_op(
      context.probe,
      request,
      () => context.output.clear(),
      (req, saved_inputs) => execute_business(context, req, saved_inputs),
      () => {
        let (wire, _, missing_font) = execute_business(
          context,
          { "operation": "query" },
          @common.abi_new_inputs(),
        )
        (wire, missing_font)
      },
    )
  }
  context.output.clear()
  context.probe.clear_pending_requests()
  let (wire, committed, missing_font) = execute_business(
    context, request, active_inputs,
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
    context.layout = None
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
  if context.docx is Some(host) {
    host.close()
  }
  context.docx = None
  if context.ranged is Some(ranged) {
    ranged.close()
  }
  context.ranged = None
  if context.stream is Some(writer) {
    writer.cancel()
  }
  context.stream = None
  context.layout = None
  context.semantic_pages = None
  context.images.clear()
  context.candidates.clear()
  context.templates.clear()
  for diff in context.diffs {
    diff.close()
  }
  context.diffs.clear()
}

///|
pub fn take_output(context : Context, slot : Int32) -> Bytes? {
  context.output.take(slot)
}
