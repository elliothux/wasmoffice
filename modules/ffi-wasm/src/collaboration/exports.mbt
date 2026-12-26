///|
struct Context {
  session : @replica.ReplicaSession
  output : @bridge_common.OutputBytes
  mut closed : Bool
}

///|
#export_name("abi_new_bytes")
pub fn abi_new_bytes(length : Int32) -> FixedArray[Byte] {
  @wasm.abi_new_bytes(length)
}

///|
#export_name("abi_write_bytes")
pub fn abi_write_bytes(
  bytes : FixedArray[Byte],
  offset : Int32,
  count : Int32,
) -> Unit {
  @wasm.abi_write_bytes(bytes, offset, count)
}

///|
#export_name("abi_read_bytes")
pub fn abi_read_bytes(bytes : Bytes, offset : Int32, count : Int32) -> Unit {
  @wasm.abi_read_bytes(bytes, offset, count)
}

///|
#export_name("abi_byte_length")
pub fn abi_byte_length(bytes : Bytes) -> Int32 {
  @wasm.abi_byte_length(bytes)
}

///|
#export_name("abi_new_inputs")
pub fn abi_new_inputs() -> @bridge_common.InputBytes {
  @wasm.abi_new_inputs()
}

///|
#export_name("abi_push_bytes")
pub fn abi_push_bytes(
  input : @bridge_common.InputBytes,
  bytes : FixedArray[Byte],
) -> Unit {
  @wasm.abi_push_bytes(input, bytes)
}

///|
#export_name("abi_version")
pub fn abi_version() -> Int32 {
  @wasm.abi_version()
}

///|
#export_name("collab_new")
pub fn new_context() -> Context {
  {
    session: @replica.ReplicaSession::new(),
    output: @bridge_common.OutputBytes::new(),
    closed: false,
  }
}

///|
fn read_input_attachments(
  inputs : @bridge_common.InputBytes,
) -> Array[Bytes] raise @failure.Failure {
  let count = inputs.parts.length()
  guard count <= @replica.MaxReplicaAttachments else {
    @failure.reject("limit-exceeded", "Too many input attachments")
  }
  let out : Array[Bytes] = []
  let mut slot = 0
  while slot < count {
    let bytes = inputs.read({ value: slot, }, @replica.MaxReplicaInputBytes)
    out.push(bytes)
    slot += 1
  }
  out
}

///|
#export_name("collab_call")
pub fn call_wire(
  context : Context,
  input : String,
  inputs : @bridge_common.InputBytes,
) -> String {
  context.output.clear()
  @bridge_common.response(() => {
    errdefer context.output.clear()
    guard !context.closed else {
      @failure.reject("closed-session", "Session is closed")
    }
    let attachments = read_input_attachments(inputs)
    let (value, outputs) = context.session.dispatch(input, attachments) catch {
      @replica.ReplicaError(code~, message~) => @failure.reject(code, message)
    }
    for bytes in outputs {
      ignore(context.output.add(bytes))
    }
    value
  })
}

///|
#export_name("collab_output")
pub fn take_output(context : Context, slot : Int32) -> Bytes? {
  context.output.take(slot)
}

///|
#export_name("collab_close")
pub fn close(context : Context) -> Unit {
  if context.closed {
    return
  }
  context.closed = true
  context.session.close()
  context.output.clear()
}
