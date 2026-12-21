///|
/// Public ABI version shared by Wasm and native FFI hosts.
pub const AbiVersion : Int32 = 19

///|
pub fn abi_version() -> Int32 {
  AbiVersion
}

///|
/// A nonnegative i32 that rejects fractional JSON numbers before conversion.
pub(all) struct RequestInt {
  value : Int32
}

///|
pub extend RequestInt with @json.FromJson::{from_json}

///|
pub impl @json.FromJson for RequestInt with fn from_json(input, path) {
  guard input is Number(value, ..) &&
    value >= 0.0 &&
    value <= 2147483647.0 &&
    value == value.to_int().to_double() else {
    raise @json.JsonDecodeError((path, "Expected a nonnegative i32"))
  }
  { value: value.to_int(), }
}

///|
pub impl ToJson for RequestInt with fn to_json(self) {
  Json(self.value.to_double())
}

///|
/// A nonnegative integer that JSON can represent exactly, up to 2^53 - 1.
pub(all) struct RequestInt64 {
  value : Int64
}

///|
pub extend RequestInt64 with @json.FromJson::{from_json}

///|
pub impl @json.FromJson for RequestInt64 with fn from_json(input, path) {
  guard input is Number(value, ..) &&
    value >= 0.0 &&
    value <= 9007199254740991.0 &&
    value == value.to_int64().to_double() else {
    raise @json.JsonDecodeError((path, "Expected a nonnegative safe integer"))
  }
  { value: value.to_int64(), }
}

///|
pub impl ToJson for RequestInt64 with fn to_json(self) {
  Json(self.value.to_double())
}

///|
/// Decimal 64-bit unsigned offset encoded as a JSON string on the wire.
pub(all) struct DecimalOffset64 {
  value : String
}

///|
pub extend DecimalOffset64 with @json.FromJson::{from_json}

///|
pub impl @json.FromJson for DecimalOffset64 with fn from_json(input, path) {
  guard input is String(value) &&
    !value.is_empty() &&
    value.length() <= 20 &&
    value.iter().all(c => c.is_ascii_digit()) &&
    (value.length() < 20 || value <= "18446744073709551615") else {
    raise @json.JsonDecodeError((path, "Expected a decimal 64-bit offset"))
  }
  { value, }
}

///|
pub impl ToJson for DecimalOffset64 with fn to_json(self) {
  Json(self.value)
}

///|
/// A finite JSON number; textual NaN/Infinity are never numeric input.
pub(all) struct RequestNumber {
  value : Double
}

///|
pub extend RequestNumber with @json.FromJson::{from_json}

///|
pub impl @json.FromJson for RequestNumber with fn from_json(input, path) {
  guard input is Number(value, ..) && !value.is_nan() && !value.is_inf() else {
    raise @json.JsonDecodeError((path, "Expected a finite JSON number"))
  }
  { value, }
}

///|
pub impl ToJson for RequestNumber with fn to_json(self) {
  Json(self.value)
}

///|
/// A nonnegative UTF-16 code-unit offset.
pub(all) struct Utf16Offset {
  value : Int32
}

///|
pub extend Utf16Offset with @json.FromJson::{from_json}

///|
pub impl @json.FromJson for Utf16Offset with fn from_json(input, path) {
  let decoded : RequestInt = @json.from_json(input, path~)
  { value: decoded.value, }
}

///|
pub impl ToJson for Utf16Offset with fn to_json(self) {
  Json(self.value.to_double())
}

///|
/// Require the field while accepting an explicit JSON null.
pub(all) struct RequiredNullable[T] {
  value : T?
}

///|
pub extend RequiredNullable with @json.FromJson::{from_json}

///|
pub impl[T : @json.FromJson] @json.FromJson for RequiredNullable[T] with fn from_json(
  input,
  path,
) {
  {
    value: if input is Null {
      None
    } else {
      Some(@json.from_json(input, path~))
    },
  }
}

///|
pub impl[T : ToJson] ToJson for RequiredNullable[T] with fn to_json(self) {
  match self.value {
    Some(value) => ToJson::to_json(value)
    None => Json::null()
  }
}

///|
/// Input byte attachment slot index on the wire; exposed as Uint8Array to TS hosts.
pub(all) struct AttachmentSlot {
  slot : RequestInt
}

///|
pub extend AttachmentSlot with @json.FromJson::{from_json}

///|
pub impl @json.FromJson for AttachmentSlot with fn from_json(input, path) {
  { slot: @json.from_json(input, path~), }
}

///|
pub impl ToJson for AttachmentSlot with fn to_json(self) {
  ToJson::to_json(self.slot)
}

///|
/// Nullable input byte attachment slot; exposed as Uint8Array | null to TS hosts.
pub(all) struct NullableAttachmentSlot {
  slot : RequestInt?
}

///|
pub extend NullableAttachmentSlot with @json.FromJson::{from_json}

///|
pub impl @json.FromJson for NullableAttachmentSlot with fn from_json(
  input,
  path,
) {
  {
    slot: if input is Null {
      None
    } else {
      Some(@json.from_json(input, path~))
    },
  }
}

///|
pub impl ToJson for NullableAttachmentSlot with fn to_json(self) {
  match self.slot {
    Some(slot) => ToJson::to_json(slot)
    None => Json::null()
  }
}

///|
/// Output byte slot index on the wire; decoded to Uint8Array at host boundary.
pub(all) struct OutputSlot {
  slot : Int32
}

///|
pub impl ToJson for OutputSlot with fn to_json(self) {
  Json(self.slot.to_double())
}

///|
/// Nullable output byte slot; decoded to Uint8Array | null at host boundary.
pub(all) struct NullableOutputSlot {
  slot : Int32?
}

///|
pub impl ToJson for NullableOutputSlot with fn to_json(self) {
  match self.slot {
    Some(slot) => Json(slot.to_double())
    None => Json::null()
  }
}

///|
/// Binary scene slot index on the wire; decoded to FlatScene ArrayBuffer at host boundary.
pub(all) struct SceneSlot {
  slot : Int32
}

///|
pub impl ToJson for SceneSlot with fn to_json(self) {
  Json(self.slot.to_double())
}

///|
pub fn font_profile(input : Json) -> Map[String, String] raise @failure.Failure {
  guard input is Object(fields) && fields.length() <= 256 else {
    @failure.reject(
      "invalid-operation", "Explicit bounded font profile is required",
    )
  }
  let profile : Map[String, String] = Map([])
  for key, value in fields {
    guard value is String(identity) &&
      key.length() <= 256 &&
      identity.length() <= 256 else {
      @failure.reject("invalid-operation", "Invalid font profile")
    }
    profile[key] = identity
  }
  profile
}

///|
pub(all) struct RequestProfile {
  value : Map[String, String]
}

///|
pub extend RequestProfile with @json.FromJson::{from_json}

///|
pub impl @json.FromJson for RequestProfile with fn from_json(input, path) {
  let value = font_profile(input) catch {
    @failure.Failure(message~, ..) =>
      raise @json.JsonDecodeError((path, message))
  }
  { value, }
}

///|
pub impl ToJson for RequestProfile with fn to_json(self) {
  let out : Map[String, Json] = Map([])
  for k, v in self.value {
    out[k] = Json(v)
  }
  Json(out)
}

///|
/// Keep decoding failures in the existing public error envelope.
pub fn[T : @json.FromJson] request(input : Json) -> T raise @failure.Failure {
  @json.from_json(input) catch {
    @json.JsonDecodeError((path, message)) =>
      @failure.reject(
        "invalid-operation",
        "Invalid request \{path}: \{message}",
      )
  }
}

///|
#derive(@json.FromJson)
pub(all) struct OperationRequest {
  operation : String
}

///|
pub extend OperationRequest with @json.FromJson::{from_json}

///|
#derive(@json.FromJson)
pub(all) struct ActionRequest {
  action : String
}

///|
pub extend ActionRequest with @json.FromJson::{from_json}

///|
#derive(@json.FromJson)
pub(all) struct BytesRequest {
  bytes : RequestInt
}

///|
pub extend BytesRequest with @json.FromJson::{from_json}

///|
#derive(@json.FromJson)
pub(all) struct RevisionRequest {
  revision : RequestInt
}

///|
pub extend RevisionRequest with @json.FromJson::{from_json}

///|
pub fn request_revision(input : Json) -> Int32 raise @failure.Failure {
  let command : RevisionRequest = request(input)
  command.revision.value
}
