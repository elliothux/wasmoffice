///|
struct Context {
  output : @bridge_common.OutputBytes
  mut inputs : @bridge_common.InputBytes
  mut closed : Bool
}

///|
#derive(ToJson)
priv struct ImportResponse {
  targetFormat : String
  template : Bool
  previewOnly : Bool
  previewAvailable : Bool
  diagnostics : Array[@imp_common.ImportDiagnostic]
  lossReport : Array[@imp_common.ImportLossItem]
}

///|
fn parse_opt_i64(
  fields : Map[String, Json],
  key : String,
  fallback : Int64,
) -> Int64 raise @failure.Failure {
  match fields.get(key) {
    None | Some(Null) => fallback
    Some(Number(v, ..)) => {
      let i = v.to_int64()
      guard v >= 0.0 && v <= 9007199254740991.0 && i.to_double() == v else {
        @failure.reject("invalid-operation", "Invalid budget field: \{key}")
      }
      i.min(fallback)
    }
    _ => @failure.reject("invalid-operation", "Invalid budget field: \{key}")
  }
}

///|
fn parse_opt_i32(
  fields : Map[String, Json],
  key : String,
  fallback : Int32,
) -> Int32 raise @failure.Failure {
  match fields.get(key) {
    None | Some(Null) => fallback
    Some(Number(v, ..)) => {
      let i = v.to_int()
      guard v >= 0.0 && v <= 2147483647.0 && i.to_double() == v else {
        @failure.reject("invalid-operation", "Invalid budget field: \{key}")
      }
      i.min(fallback)
    }
    _ => @failure.reject("invalid-operation", "Invalid budget field: \{key}")
  }
}

///|
fn parse_budget(json : Json) -> @imp_common.ImportBudget raise @failure.Failure {
  let d = @imp_common.ImportBudget::default()
  guard json is Object(root) else { return d }
  match root.get("budget") {
    None | Some(Null) => d
    Some(Object(b)) => {
      let max_inflate = parse_opt_i64(
        b,
        "maxInflateBytes",
        d.total_inflate_bytes,
      )
      let max_output = parse_opt_i64(b, "maxOutputBytes", d.max_output_bytes)
      {
        ..d,
        total_inflate_bytes: max_inflate,
        entry_bytes: d.entry_bytes.min(max_inflate),
        max_objects: parse_opt_i32(b, "maxObjects", d.max_objects),
        max_pixels: parse_opt_i64(b, "maxPixels", d.max_pixels),
        max_steps: parse_opt_i32(b, "maxSteps", d.max_steps),
        max_output_bytes: max_output,
      }
    }
    _ => @failure.reject("invalid-operation", "Invalid budget object")
  }
}

///|
fn parse_opt_string(
  fields : Map[String, Json],
  key : String,
) -> String? raise @failure.Failure {
  match fields.get(key) {
    None | Some(Null) => None
    Some(String(s)) => Some(s)
    _ => @failure.reject("invalid-operation", "Invalid string field: \{key}")
  }
}

///|
fn detect_odf_format(
  bytes : Bytes,
  budget : @imp_common.ImportBudget,
) -> String raise @failure.Failure {
  let zip = @imp_common.SafeZip::open(bytes, budget)
  defer zip.close()
  if zip.read_ci("mimetype") is Some(raw) {
    let (mt, _) = @imp_common.decode_charset(raw, "utf-8")
    let lower = mt.trim(chars=" \t\r\n").to_owned().to_lower()
    if lower.contains("opendocument.text") {
      return "odt"
    }
    if lower.contains("opendocument.spreadsheet") {
      return "ods"
    }
    if lower.contains("opendocument.presentation") {
      return "odp"
    }
  }
  if zip.read_xml_ci("META-INF/manifest.xml") is Some(doc) {
    for node in doc.nodes() {
      if node.name == "file-entry" &&
        @imp_common.xml_attr(node, "full-path") == Some("/") {
        let mt = @imp_common.xml_attr(node, "media-type")
          .unwrap_or("")
          .to_lower()
        if mt.contains("opendocument.text") {
          return "odt"
        }
        if mt.contains("opendocument.spreadsheet") {
          return "ods"
        }
        if mt.contains("opendocument.presentation") {
          return "odp"
        }
      }
    }
  }
  @failure.reject("unsupported-format", "Unrecognized ODF package format")
}

///|
fn dispatch_import(
  context : Context,
  request : Json,
) -> Json raise @failure.Failure {
  guard request is Object(fields) else {
    @failure.reject("invalid-operation", "Expected JSON request object")
  }
  let op = @bridge_common.field_string(request, "operation")
  guard op == "importBytes" else {
    @failure.reject("invalid-operation", "Unknown importer operation: \{op}")
  }
  let slot = @bridge_common.field_int(request, "bytes")
  let bytes = context.inputs.read(
    { value: slot, },
    @bridge_common.InputByteBudget,
  )
  let budget = parse_budget(request)
  let fmt = match parse_opt_string(fields, "format") {
    Some(s) if !s.trim(chars=" \t\r\n").is_empty() =>
      s.trim(chars=" \t\r\n").to_owned().to_lower()
    _ => detect_odf_format(bytes, budget)
  }
  let res = match fmt {
    "odt" | "ott" => @imp.import_odt(bytes, budget~)
    "ods" | "ots" => @imp.import_ods(bytes, budget~)
    "odp" | "otp" => @imp.import_odp(bytes, budget~)
    _ => @failure.reject("unsupported-format", "Unsupported ODF format: \{fmt}")
  }
  ignore(context.output.add(res.package_bytes))
  let preview_available = res.preview_pdf_bytes is Some(_)
  if !res.preview_only && res.preview_pdf_bytes is Some(pdf) {
    ignore(context.output.add(pdf))
  }
  let resp : ImportResponse = {
    targetFormat: res.target_format,
    template: res.template,
    previewOnly: res.preview_only,
    previewAvailable: preview_available,
    diagnostics: res.diagnostics,
    lossReport: res.loss_report,
  }
  ToJson::to_json(resp)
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
#export_name("importer_new")
pub fn new_context() -> Context {
  {
    output: @bridge_common.OutputBytes::new(),
    inputs: @bridge_common.abi_new_inputs(),
    closed: false,
  }
}

///|
#export_name("importer_call")
pub fn call_wire(
  context : Context,
  input : String,
  inputs : @bridge_common.InputBytes,
) -> String {
  let previous = context.inputs
  context.inputs = inputs
  defer {
    context.inputs = previous
  }
  context.output.clear()
  @bridge_common.response(() => {
    errdefer context.output.clear()
    guard !context.closed else {
      @failure.reject("closed-session", "Session is closed")
    }
    let req = @bridge_common.parse_request(input)
    dispatch_import(context, req)
  })
}

///|
#export_name("importer_output")
pub fn take_output(context : Context, slot : Int32) -> Bytes? {
  context.output.take(slot)
}

///|
#export_name("importer_close")
pub fn close(context : Context) -> Unit {
  if context.closed {
    return
  }
  context.closed = true
  context.output.clear()
}
