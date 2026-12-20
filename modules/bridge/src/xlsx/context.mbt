///|
#derive(ToJson)
priv struct XlsxInputLimits {
  fontBytes : Int32
  exportBytes : Int32
  drawingFragmentUnits : Int32
  imageBytes : Int32
  rgbaBytes : Int32
  delimitedBytes : Int32
  externalWorkbookBytes : Int32
}

///|
let session_handlers : Map[
  String,
  (Context, @model.Session, Json) -> Json raise @failure.Failure,
] = {
  let handlers = drawing_handlers.copy()
  for
    domain in [
      chart_handlers, shape_handlers, cell_handlers, data_handlers, thread_handlers,
      sheet_handlers, print_handlers,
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
  mut xlsx : @model.Session?
  priv mut ranged : XlsxRange?
  priv mut stream : @archive.StreamWriter?
  mut goal_search : @model.GoalSearch?
  mut closed : Bool
  images : @layout.Images
  mut layout_id : Int32
  mut xlsx_print : (@layout.PositionedDocument, Int32, Int32)?
}

///|
#export_name("xlsx_new")
pub fn new_context() -> Context {
  {
    recovery: @common.RecoveryCursor::new(),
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
      guard context.xlsx is Some(session) else {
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
      return context.domains.workbook(
        context.outlines.drawing(handler(context, request)),
      )
    }
    if analysis_handlers.get(operation) is Some(handler) {
      return context.outlines.drawing(handler(context, request))
    }
    guard context.xlsx is Some(session) else {
      @failure.reject("session-required", "Open an XLSX workbook first")
    }
    if session_handlers.get(operation) is Some(handler) {
      let value = handler(context, session, request) catch {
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
  })
}

///|
#export_name("xlsx_add_font")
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
    if context.xlsx is Some(session) {
      session.invalidate_geometry()
    }
    { "font": index }
  })
}

///|
#export_name("xlsx_close")
pub fn close(context : Context) -> Unit {
  if context.closed {
    return
  }
  context.closed = true
  context.output.clear()
  context.outlines.clear()
  context.domains.clear()
  context.probe.close()
  if context.xlsx is Some(session) {
    session.close()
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
}

///|
#export_name("xlsx_output")
pub fn take_output(context : Context, slot : Int32) -> Bytes? {
  context.output.take(slot)
}
