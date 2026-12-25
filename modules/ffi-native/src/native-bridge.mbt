///|
/// Native byte round-trip handle reusing target-independent `wasmoffice/bridge`.
#derive(Eq, Debug)
pub(all) enum NativeFormat {
  Inspect
  Docx
  Xlsx
  Pptx
  Pdf
  Importer
}

///|
priv enum NativeContext {
  Inspect(@bridge_inspect.Context)
  Docx(@bridge_docx.Context)
  Xlsx(@bridge_xlsx.Context)
  Pptx(@bridge_pptx.Context)
  Pdf(@bridge_pdf.Context)
  Importer(ImporterContext)
}

///|
struct NativeHandle {
  format : NativeFormat
  inner : NativeContext
  mut closed : Bool
}

///|
pub fn native_abi_version() -> Int32 {
  @common.abi_version()
}

///|
pub fn native_sdk_version() -> String {
  @common.sdk_version()
}

///|
pub fn native_new(format : NativeFormat) -> NativeHandle {
  let inner : NativeContext = match format {
    Inspect => Inspect(@bridge_inspect.new_context())
    Docx => Docx(@bridge_docx.new_context())
    Xlsx => Xlsx(@bridge_xlsx.new_context())
    Pptx => Pptx(@bridge_pptx.new_context())
    Pdf => Pdf(@bridge_pdf.new_context())
    Importer => Importer(ImporterContext::new())
  }
  { format, inner, closed: false, }
}

///|
pub fn NativeHandle::format(self : NativeHandle) -> NativeFormat {
  self.format
}

///|
pub fn NativeHandle::is_closed(self : NativeHandle) -> Bool {
  self.closed
}

///|
/// Copy caller-owned input buffers into isolated bridge attachments and execute.
pub fn NativeHandle::call(
  self : NativeHandle,
  request_json : String,
  attachments~ : Array[Bytes] = [],
) -> String {
  if self.closed {
    return "{\"ok\":false,\"error\":{\"code\":\"closed-session\",\"part\":\"\",\"offset\":-1,\"message\":\"Session is closed\"}}"
  }
  let inputs = @common.abi_new_inputs()
  let mut total = 0
  for attachment in attachments {
    if attachment.length() > @common.InputByteBudget - total {
      return @common.response(() => {
        @failure.reject("limit-exceeded", "Byte input exceeds budget")
      })
    }
    total += attachment.length()
  }
  for attachment in attachments {
    let copied = Bytes::makei(attachment.length(), i => attachment[i])
    inputs.push_owned(copied) catch {
      @failure.Failure(code~, part~, offset~, message~) =>
        return @common.response(() => {
          @failure.reject(code, message, part~, offset~)
        })
    }
  }
  match self.inner {
    Inspect(ctx) => @bridge_inspect.call(ctx, request_json, inputs=Some(inputs))
    Docx(ctx) => @bridge_docx.call(ctx, request_json, inputs=Some(inputs))
    Xlsx(ctx) => @bridge_xlsx.call(ctx, request_json, inputs=Some(inputs))
    Pptx(ctx) => @bridge_pptx.call(ctx, request_json, inputs=Some(inputs))
    Pdf(ctx) => @bridge_pdf.call(ctx, request_json, inputs=Some(inputs))
    Importer(ctx) => ctx.call(request_json, inputs)
  }
}

///|
pub fn NativeHandle::add_font(
  self : NativeHandle,
  bytes : Bytes,
  identity : String,
) -> String {
  if self.closed {
    return "{\"ok\":false,\"error\":{\"code\":\"closed-session\",\"part\":\"\",\"offset\":-1,\"message\":\"Session is closed\"}}"
  }
  match self.inner {
    Inspect(_) =>
      @common.response(() => {
        @failure.reject(
          "invalid-operation", "Inspect context does not accept fonts",
        )
      })
    Importer(_) =>
      @common.response(() => {
        @failure.reject(
          "invalid-operation", "Importer context does not accept fonts",
        )
      })
    Docx(ctx) => {
      let owned = FixedArray::makei(bytes.length(), i => bytes[i])
      @bridge_docx.add_font(ctx, owned, identity)
    }
    Xlsx(ctx) => {
      let owned = FixedArray::makei(bytes.length(), i => bytes[i])
      @bridge_xlsx.add_font(ctx, owned, identity)
    }
    Pptx(ctx) => {
      let owned = FixedArray::makei(bytes.length(), i => bytes[i])
      @bridge_pptx.add_font(ctx, owned, identity)
    }
    Pdf(ctx) => {
      let owned = FixedArray::makei(bytes.length(), i => bytes[i])
      @bridge_pdf.add_font(ctx, owned, identity)
    }
  }
}

///|
/// Consume an output slot once and return an owned copy of the bytes.
pub fn NativeHandle::take_output(self : NativeHandle, slot : Int32) -> Bytes? {
  if self.closed || slot < 0 {
    return None
  }
  let output = match self.inner {
    Inspect(ctx) => @bridge_inspect.take_output(ctx, slot)
    Docx(ctx) => @bridge_docx.take_output(ctx, slot)
    Xlsx(ctx) => @bridge_xlsx.take_output(ctx, slot)
    Pptx(ctx) => @bridge_pptx.take_output(ctx, slot)
    Pdf(ctx) => @bridge_pdf.take_output(ctx, slot)
    Importer(ctx) => ctx.take_output(slot)
  }
  output.map(bytes => Bytes::makei(bytes.length(), i => bytes[i]))
}

///|
pub fn NativeHandle::close(self : NativeHandle) -> Unit {
  if self.closed {
    return
  }
  self.closed = true
  match self.inner {
    Inspect(ctx) => @bridge_inspect.close(ctx)
    Docx(ctx) => @bridge_docx.close(ctx)
    Xlsx(ctx) => @bridge_xlsx.close(ctx)
    Pptx(ctx) => @bridge_pptx.close(ctx)
    Pdf(ctx) => @bridge_pdf.close(ctx)
    Importer(ctx) => ctx.close()
  }
}
