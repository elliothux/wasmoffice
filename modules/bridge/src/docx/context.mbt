///|
#derive(ToJson)
priv struct DocxInputLimits {
  fontBytes : Int32
  exportBytes : Int32
  imageBytes : Int32
  rgbaBytes : Int32
  inkPoints : Int32
  markupSourceUnits : Int32
  clipboardFragmentUnits : Int32
  textCommandUnits : Int32
  revisionEntries : Int32
}

///|
let session_handlers : Map[
  String,
  (Context, @model.Session, Json) -> Json raise @failure.Failure,
] = {
  let handlers = input_handlers.copy()
  for
    domain in [
      view_handlers, clipboard_handlers, search_handlers, format_handlers, page_handlers,
      domain_handlers, note_handlers,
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
  mut docx : @model.Session?
  priv mut ranged : DocxRange?
  priv mut stream : @archive.StreamWriter?
  mut closed : Bool
  images : @layout.Images
  mut layout_id : Int32
  mut layout : @layout.Layout?
  mut semantic_pages : (
    Array[@layout.PageFrame],
    Array[@layout.PageFrame],
    Array[Json],
  )?
}

///|
#export_name("docx_new")
pub fn new_context() -> Context {
  {
    recovery: @common.RecoveryCursor::new(),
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
    layout: None,
    semantic_pages: None,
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
    context.outlines.drawing(context.dispatch(request))
  })
}

///|
#export_name("docx_add_font")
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
#export_name("docx_close")
pub fn close(context : Context) -> Unit {
  if context.closed {
    return
  }
  context.closed = true
  context.output.clear()
  context.outlines.clear()
  context.domains.clear()
  context.probe.close()
  if context.docx is Some(session) {
    session.close()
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
}

///|
#export_name("docx_output")
pub fn take_output(context : Context, slot : Int32) -> Bytes? {
  context.output.take(slot)
}
