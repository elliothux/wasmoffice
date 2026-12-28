///|
let session_handlers : Map[
  String,
  (Context, @model.Session, Json) -> Json raise @failure.Failure,
] = {
  let handlers = drawing_handlers.copy()
  for
    domain in [
      chart_handlers, shape_handlers, cell_handlers, data_handlers, thread_handlers,
      sheet_handlers, print_handlers, p26_p28_handlers, p31_p35_handlers, p36_handlers,
      p43_handlers, p43_object_handlers,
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
  mut xlsx : @sdk_host.XlsxHost?
  mut ranged : XlsxRange?
  mut stream : @archive.StreamWriter?
  mut goal_search : @model.GoalSearch?
  mut closed : Bool
  images : @layout.Images
  mut layout_id : Int32
  mut xlsx_print : (@layout.PositionedDocument, Int32, Int32)?
  candidates : @common.CandidateCache
  templates : Array[(String, @model.XlsxTemplatePlan)]
  mut next_template_id : Int32
  diffs : Array[(String, @model.XlsxDiffSession)]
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
    xlsx: None,
    ranged: None,
    stream: None,
    goal_search: None,
    closed: false,
    images: @layout.Images::new(),
    layout_id: 0,
    xlsx_print: None,
    candidates: @common.CandidateCache::new(),
    templates: [],
    next_template_id: 1,
    diffs: [],
    next_diff_id: 1,
  }
}

///|
fn dispatch_xlsx(
  context : Context,
  operation : String,
  request : Json,
) -> Json raise @failure.Failure {
  if @common.is_recovery_step(operation) {
    guard context.xlsx is Some(host) else {
      @failure.reject("session-required", "Open a document before recovery")
    }
    return context.recovery.step(operation, request, host.revision())
  }
  if lifecycle_handlers.get(operation) is Some(handler) {
    return context.domains.workbook(
      context.outlines.drawing(handler(context, request)),
    )
  }
  if analysis_handlers.get(operation) is Some(handler) {
    return context.outlines.drawing(handler(context, request))
  }
  guard context.xlsx is Some(host) else {
    @failure.reject("session-required", "Open an XLSX workbook first")
  }
  if session_handlers.get(operation) is Some(handler) {
    let value = handler(context, host.model(), request) catch {
      @failure.Failure(..) as error => {
        if context.ranged is Some(ranged) {
          ranged.ranges.require_ranges()
        }
        raise error
      }
    }
    if context.ranged is Some(ranged) {
      ranged.ranges.clear()
    }
    return context.domains.workbook(context.outlines.drawing(value))
  }
  @failure.reject("invalid-operation", "Unknown XLSX operation")
}

///|
fn current_revision(context : Context) -> Int32 {
  match context.xlsx {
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
    let value = dispatch_xlsx(context, operation, request)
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
          context.xlsx_print = None
          if context.xlsx is Some(host) {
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
          "queryXlsx",
          { "operation": "queryXlsx" },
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
    context.xlsx_print = None
    if context.xlsx is Some(host) {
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
  if context.xlsx is Some(host) {
    host.close()
  }
  context.xlsx = None
  if context.ranged is Some(ranged) {
    ranged.close()
  }
  context.ranged = None
  if context.stream is Some(writer) {
    writer.cancel()
  }
  context.stream = None
  context.goal_search = None
  context.xlsx_print = None
  context.images.clear()
  context.candidates.clear()
  context.templates.clear()
  for pair in context.diffs {
    pair.1.close()
  }
  context.diffs.clear()
}

///|
pub fn take_output(context : Context, slot : Int32) -> Bytes? {
  context.output.take(slot)
}
