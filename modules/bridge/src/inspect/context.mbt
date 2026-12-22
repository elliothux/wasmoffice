///|
priv struct InspectReaderState {
  size : Int64
  budget : @probe.ProbeBudget
  hint : @probe.ProbeHint
  ranges : @common.RangeInput
  cache : @probe.ProbeCache
}

///|
struct Context {
  output : @common.OutputBytes
  mut inputs : @common.InputBytes
  mut ranged : InspectReaderState?
  mut closed : Bool
}

///|
#derive(@json.FromJson)
priv struct InspectBytesRequest {
  bytes : @common.RequestInt
  maxReadBytes : @common.RequestInt64?
  maxRangeRequests : @common.RequestInt?
  maxMetadataInflateBytes : @common.RequestInt?
  filename : String?
  mime : String?
}

///|
#derive(@json.FromJson)
priv struct StartInspectReaderRequest {
  size : @common.RequestInt64
  maxReadBytes : @common.RequestInt64?
  maxRangeRequests : @common.RequestInt?
  maxMetadataInflateBytes : @common.RequestInt?
  filename : String?
  mime : String?
}

///|
#derive(@json.FromJson)
priv struct SupplyInspectRangeRequest {
  offset : @common.RequestInt64?
  bytes : @common.RequestInt
}

///|
fn resolve_budget(
  max_read_bytes : @common.RequestInt64?,
  max_range_requests : @common.RequestInt?,
  max_metadata_inflate_bytes : @common.RequestInt?,
) -> @probe.ProbeBudget {
  let defaults = @probe.ProbeBudget::default()
  {
    max_read_bytes: match max_read_bytes {
      Some(value) => value.value
      None => defaults.max_read_bytes
    },
    max_range_requests: match max_range_requests {
      Some(value) => value.value
      None => defaults.max_range_requests
    },
    max_metadata_inflate_bytes: match max_metadata_inflate_bytes {
      Some(value) => value.value
      None => defaults.max_metadata_inflate_bytes
    },
  }
}

///|
fn resolve_hint(filename : String?, mime : String?) -> @probe.ProbeHint {
  { filename, mime, }
}

///|
pub fn new_context() -> Context {
  {
    output: @common.OutputBytes::new(),
    inputs: @common.abi_new_inputs(),
    ranged: None,
    closed: false,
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
  @common.response(() => {
    errdefer context.output.clear()
    guard !context.closed else {
      @failure.reject("closed-session", "Session is closed")
    }
    let request = @common.parse_request(input)
    context.dispatch(request)
  })
}

///|
pub fn take_output(context : Context, slot : Int32) -> Bytes? {
  context.output.take(slot)
}

///|
pub fn close(context : Context) -> Unit {
  if context.closed {
    return
  }
  context.closed = true
  context.output.clear()
  if context.ranged is Some(ranged) {
    ranged.ranges.clear()
    ranged.cache.clear()
  }
  context.ranged = None
}

///|
fn Context::dispatch(
  self : Context,
  request : Json,
) -> Json raise @failure.Failure {
  let command : @common.OperationRequest = @common.request(request)
  match command.operation {
    "inspectBytes" => self.inspect_bytes(request)
    "startInspectReader" => self.start_inspect_reader(request)
    "stepInspectReader" => self.step_inspect_reader()
    "supplyInspectRange" => self.supply_inspect_range(request)
    "cancelInspectReader" => self.cancel_inspect_reader()
    _ => @failure.reject("invalid-operation", "Unknown inspect operation")
  }
}

///|
fn Context::inspect_bytes(
  self : Context,
  input : Json,
) -> Json raise @failure.Failure {
  let command : InspectBytesRequest = @common.request(input)
  let bytes = self.inputs.read(command.bytes, @common.InputByteBudget)
  let budget = resolve_budget(
    command.maxReadBytes,
    command.maxRangeRequests,
    command.maxMetadataInflateBytes,
  )
  let hint = resolve_hint(command.filename, command.mime)
  let report = @probe.probe_bytes(bytes, budget~, hint~)
  ToJson::to_json(report)
}

///|
fn Context::start_inspect_reader(
  self : Context,
  input : Json,
) -> Json raise @failure.Failure {
  let command : StartInspectReaderRequest = @common.request(input)
  if self.ranged is Some(prev) {
    prev.ranges.clear()
    prev.cache.clear()
    self.ranged = None
  }
  let budget = resolve_budget(
    command.maxReadBytes,
    command.maxRangeRequests,
    command.maxMetadataInflateBytes,
  )
  let hint = resolve_hint(command.filename, command.mime)
  self.ranged = Some({
    size: command.size.value,
    budget,
    hint,
    ranges: @common.RangeInput::new(),
    cache: @probe.ProbeCache::new(),
  })
  { "ready": true }
}

///|
fn Context::step_inspect_reader(self : Context) -> Json raise @failure.Failure {
  guard self.ranged is Some(ranged) else {
    @failure.reject("invalid-operation", "Inspect source reader is unavailable")
  }
  let report = @probe.probe_source(
    ranged.size,
    (off, len) => ranged.ranges.read(off, len),
    budget=ranged.budget,
    hint=ranged.hint,
    cache=ranged.cache,
  ) catch {
    @failure.Failure(..) as error => {
      ranged.ranges.require_ranges()
      ranged.ranges.clear()
      ranged.cache.clear()
      self.ranged = None
      raise error
    }
  }
  ranged.ranges.require_ranges()
  ranged.ranges.clear()
  ranged.cache.clear()
  self.ranged = None
  ToJson::to_json(report)
}

///|
fn Context::supply_inspect_range(
  self : Context,
  input : Json,
) -> Json raise @failure.Failure {
  guard self.ranged is Some(ranged) else {
    @failure.reject("invalid-operation", "Inspect source reader is unavailable")
  }
  let command : SupplyInspectRangeRequest = @common.request(input)
  ignore(command.offset)
  ranged.ranges.supply(self.inputs, command.bytes)
  { "ok": true }
}

///|
fn Context::cancel_inspect_reader(self : Context) -> Json {
  if self.ranged is Some(ranged) {
    ranged.ranges.clear()
    ranged.cache.clear()
  }
  self.ranged = None
  { "ok": true }
}
