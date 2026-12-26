///|
let custom_obj_ns_uri = "urn:wasmoffice:custom-objects:1"

///|
let custom_obj_part = "customXml/wasmoffice-custom-objects.xml"

///|
let custom_obj_rel_id = "odCustomObjects"

///|
let custom_obj_rel_type = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/customXml"

///|
let custom_obj_pkg_rel_uri = "http://schemas.openxmlformats.org/package/2006/relationships"

///|
let custom_obj_content_types_uri = "http://schemas.openxmlformats.org/package/2006/content-types"

///|
let custom_obj_office_rel_uri = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"

///|
let custom_obj_pic_uri = "http://schemas.openxmlformats.org/drawingml/2006/picture"

///|
let custom_obj_max_count : Int32 = 256

///|
let custom_obj_max_payload_bytes : Int32 = 262144

///|
let custom_obj_max_scene_bytes : Int32 = 131072

///|
let custom_obj_max_scene_ops : Int32 = 512

///|
let custom_obj_max_scene_depth : Int32 = 8

///|
let custom_obj_max_png_bytes : Int32 = 16777216

///|
let custom_obj_max_png_dim : Int32 = 8192

///|
let custom_obj_max_pixels : Int64 = 16777216L

///|
pub(all) struct CustomObjectGeometry {
  x : Double
  y : Double
  width : Double
  height : Double
  rotation : Double
  target : String
  anchor : String
}

///|
pub(all) struct CustomObjectSpec {
  pluginId : String
  ns : String
  objectId : String
  version : String
  payloadJson : String
  geometry : CustomObjectGeometry
  vectorScene : Json?
}

///|
priv struct StoredCustomObject {
  pluginId : String
  ns : String
  objectId : String
  version : String
  payloadJson : String
  geometry : CustomObjectGeometry
  vectorScene : Json?
  mediaPart : String
  relId : String
  drawingId : Int32
  widthPx : Int32
  heightPx : Int32
}

///|
fn custom_obj_utf8_len(value : String) -> Int32 {
  @utf8.encode(value).length()
}

///|
fn custom_obj_is_id_char(c : Char) -> Bool {
  let code = c.to_int()
  (code >= 48 && code <= 57) ||
  (code >= 65 && code <= 90) ||
  (code >= 97 && code <= 122) ||
  code == 45 ||
  code == 46 ||
  code == 58 ||
  code == 95
}

///|
fn check_custom_obj_id(
  value : String,
  label : String,
) -> Unit raise @failure.Failure {
  guard !value.is_empty() &&
    custom_obj_utf8_len(value) <= 128 &&
    value.iter().all(custom_obj_is_id_char) else {
    @failure.reject(
      "invalid-operation",
      "\{label} must be 1..128 ASCII identifier bytes",
    )
  }
}

///|
fn check_custom_obj_text_field(
  value : String,
  max_bytes : Int32,
  allow_empty : Bool,
  allow_ws : Bool,
  label : String,
) -> Unit raise @failure.Failure {
  guard (allow_empty || !value.is_empty()) &&
    custom_obj_utf8_len(value) <= max_bytes else {
    @failure.reject(
      "limit-exceeded",
      "\{label} exceeds byte budget or is empty",
    )
  }
  for c in value {
    let code = c.to_int()
    if code < 32 || code == 127 {
      if allow_ws && (code == 9 || code == 10) {
        continue
      }
      @failure.reject(
        "invalid-operation",
        "\{label} contains unsupported control characters",
      )
    }
  }
}

///|
fn check_custom_obj_payload(payload : String) -> Unit raise @failure.Failure {
  guard custom_obj_utf8_len(payload) <= custom_obj_max_payload_bytes else {
    @failure.reject(
      "limit-exceeded", "Custom object payloadJson exceeds 262144 bytes",
    )
  }
  guard @xml.valid_text(payload) else {
    @failure.reject(
      "invalid-operation", "Custom object payloadJson contains invalid XML characters",
    )
  }
  ignore(
    @json.parse(payload) catch {
      _ =>
        @failure.reject(
          "invalid-operation", "Custom object payloadJson must be valid JSON",
        )
    },
  )
}

///|
fn check_custom_obj_finite(
  value : Double,
  min : Double,
  max : Double,
  label : String,
) -> Unit raise @failure.Failure {
  guard !value.is_nan() && !value.is_inf() && value >= min && value <= max else {
    @failure.reject("invalid-operation", "\{label} is out of bounds")
  }
}

///|
fn check_custom_obj_geometry(
  g : CustomObjectGeometry,
) -> Unit raise @failure.Failure {
  check_custom_obj_finite(g.x, -14400.0, 14400.0, "geometry.x")
  check_custom_obj_finite(g.y, -14400.0, 14400.0, "geometry.y")
  check_custom_obj_finite(g.width, 0.1, 14400.0, "geometry.width")
  check_custom_obj_finite(g.height, 0.1, 14400.0, "geometry.height")
  check_custom_obj_finite(g.rotation, -3600.0, 3600.0, "geometry.rotation")
  check_custom_obj_text_field(g.target, 256, true, false, "geometry.target")
  check_custom_obj_text_field(g.anchor, 128, true, false, "geometry.anchor")
}

///|
fn custom_obj_u32_be(bytes : Bytes, offset : Int32) -> Int64 {
  bytes[offset].to_int().to_int64() * 16777216L +
  bytes[offset + 1].to_int().to_int64() * 65536L +
  bytes[offset + 2].to_int().to_int64() * 256L +
  bytes[offset + 3].to_int().to_int64()
}

///|
fn check_custom_obj_png(bytes : Bytes) -> (Int32, Int32) raise @failure.Failure {
  guard bytes.length() >= 45 && bytes.length() <= custom_obj_max_png_bytes else {
    @failure.reject(
      "invalid-image", "Custom object fallback PNG exceeds byte bounds or is truncated",
    )
  }
  guard bytes[0:8] == b"\x89PNG\x0d\x0a\x1a\x0a" else {
    @failure.reject(
      "invalid-image", "Custom object fallback image must have a valid PNG signature",
    )
  }
  guard custom_obj_u32_be(bytes, 8) == 13L && bytes[12:16] == b"IHDR" else {
    @failure.reject(
      "invalid-image", "Custom object fallback PNG requires a valid IHDR chunk",
    )
  }
  let width = custom_obj_u32_be(bytes, 16)
  let height = custom_obj_u32_be(bytes, 20)
  guard width >= 1L &&
    width <= custom_obj_max_png_dim.to_int64() &&
    height >= 1L &&
    height <= custom_obj_max_png_dim.to_int64() &&
    width * height <= custom_obj_max_pixels else {
    @failure.reject(
      "limit-exceeded", "Custom object fallback PNG dimensions exceed pixel budget",
    )
  }
  @image.check_decoded_byte_budget(bytes, @layout.ImageBytes, "custom-object")
  let (ext, _, info_w, info_h) = @image.type_info(bytes)
  guard ext == "png" && info_w == width.to_int() && info_h == height.to_int() else {
    @failure.reject(
      "invalid-image", "Custom object fallback image must be a valid PNG",
    )
  }
  guard @image.decode_plain_raster(bytes) is Some((dec_w, dec_h, _)) &&
    dec_w == info_w &&
    dec_h == info_h else {
    @failure.reject(
      "invalid-image", "Custom object fallback PNG failed pixel decoding",
    )
  }
  (info_w, info_h)
}

///|
fn custom_obj_has_forbidden_ref(value : String) -> Bool {
  let lower = value.to_lower()
  lower.contains("javascript:") ||
  lower.contains("vbscript:") ||
  lower.contains("http://") ||
  lower.contains("https://") ||
  lower.contains("data:") ||
  lower.contains("file:") ||
  lower.contains("url(") ||
  lower.contains("<script")
}

///|
fn custom_obj_is_hex_digit(c : Char) -> Bool {
  let code = c.to_int()
  (code >= 48 && code <= 57) ||
  (code >= 65 && code <= 70) ||
  (code >= 97 && code <= 102)
}

///|
fn check_custom_obj_color(
  value : Json,
  label : String,
) -> Unit raise @failure.Failure {
  guard value is String(text) else {
    @failure.reject("invalid-operation", "\{label} must be a hex color string")
  }
  if text.to_lower() == "none" {
    return
  }
  let len = text.length()
  guard (len == 4 || len == 5 || len == 7 || len == 9) &&
    text.has_prefix("#") &&
    text[1:].iter().all(custom_obj_is_hex_digit) else {
    @failure.reject("invalid-operation", "\{label} must be a valid hex color")
  }
}

///|
fn check_custom_obj_scene_num(
  value : Json,
  min : Double,
  max : Double,
  label : String,
) -> Unit raise @failure.Failure {
  guard value is Number(n, ..) else {
    @failure.reject("invalid-operation", "\{label} must be a finite number")
  }
  check_custom_obj_finite(n, min, max, label)
}

///|
fn check_custom_obj_path_d(value : Json) -> Unit raise @failure.Failure {
  guard value is String(d) && !d.is_empty() && d.length() <= 8192 else {
    @failure.reject(
      "invalid-operation", "vectorScene path.d must be 1..8192 chars",
    )
  }
  guard !custom_obj_has_forbidden_ref(d) else {
    @failure.reject(
      "invalid-operation", "vectorScene path.d contains forbidden reference",
    )
  }
  for c in d {
    if !"MmLlHhVvCcSsQqTtAaZz0123456789.,+- \t\r\n".contains(c.to_string()) {
      @failure.reject(
        "invalid-operation", "vectorScene path.d contains disallowed characters",
      )
    }
  }
}

///|
fn check_custom_obj_scene_ops(
  items : Array[Json],
  depth : Int32,
  count : Ref[Int32],
) -> Unit raise @failure.Failure {
  guard depth <= custom_obj_max_scene_depth else {
    @failure.reject("limit-exceeded", "vectorScene nesting depth exceeds limit")
  }
  for item in items {
    count.val += 1
    guard count.val <= custom_obj_max_scene_ops else {
      @failure.reject("limit-exceeded", "vectorScene op count exceeds limit")
    }
    guard item is Object(fields) else {
      @failure.reject(
        "invalid-operation", "vectorScene entry must be a JSON object",
      )
    }
    guard fields.get("op") is Some(String(kind)) else {
      @failure.reject(
        "invalid-operation", "vectorScene op requires string kind",
      )
    }
    let allowed : Array[String] = match kind {
      "rect" =>
        [
          "op", "x", "y", "width", "height", "fill", "stroke", "strokeWidth", "opacity",
          "rx", "ry",
        ]
      "circle" =>
        ["op", "cx", "cy", "r", "fill", "stroke", "strokeWidth", "opacity"]
      "line" =>
        ["op", "x1", "y1", "x2", "y2", "stroke", "strokeWidth", "opacity"]
      "path" => ["op", "d", "fill", "stroke", "strokeWidth", "opacity"]
      "text" =>
        ["op", "text", "x", "y", "fontSize", "fill", "opacity", "fontFamily"]
      "group" => ["op", "children", "x", "y", "opacity"]
      _ =>
        @failure.reject(
          "invalid-operation",
          "Unsupported vectorScene op: \{kind}",
        )
    }
    for key, val in fields {
      guard allowed.contains(key) else {
        @failure.reject(
          "invalid-operation",
          "Disallowed vectorScene property '\{key}' on op '\{kind}'",
        )
      }
      if val is String(s) && custom_obj_has_forbidden_ref(s) {
        @failure.reject(
          "invalid-operation",
          "vectorScene property '\{key}' contains forbidden script or URL reference",
        )
      }
    }
    if fields.get("fill") is Some(v) {
      check_custom_obj_color(v, "vectorScene.fill")
    }
    if fields.get("stroke") is Some(v) {
      check_custom_obj_color(v, "vectorScene.stroke")
    }
    if fields.get("strokeWidth") is Some(v) {
      check_custom_obj_scene_num(v, 0.0, 1000.0, "vectorScene.strokeWidth")
    }
    if fields.get("opacity") is Some(v) {
      check_custom_obj_scene_num(v, 0.0, 1.0, "vectorScene.opacity")
    }
    match kind {
      "rect" => {
        guard fields.get("x") is Some(x) &&
          fields.get("y") is Some(y) &&
          fields.get("width") is Some(w) &&
          fields.get("height") is Some(h) else {
          @failure.reject(
            "invalid-operation", "vectorScene rect requires x, y, width, height",
          )
        }
        check_custom_obj_scene_num(x, -100000.0, 100000.0, "rect.x")
        check_custom_obj_scene_num(y, -100000.0, 100000.0, "rect.y")
        check_custom_obj_scene_num(w, 0.0, 100000.0, "rect.width")
        check_custom_obj_scene_num(h, 0.0, 100000.0, "rect.height")
        if fields.get("rx") is Some(rx) {
          check_custom_obj_scene_num(rx, 0.0, 100000.0, "rect.rx")
        }
        if fields.get("ry") is Some(ry) {
          check_custom_obj_scene_num(ry, 0.0, 100000.0, "rect.ry")
        }
      }
      "circle" => {
        guard fields.get("cx") is Some(cx) &&
          fields.get("cy") is Some(cy) &&
          fields.get("r") is Some(r) else {
          @failure.reject(
            "invalid-operation", "vectorScene circle requires cx, cy, r",
          )
        }
        check_custom_obj_scene_num(cx, -100000.0, 100000.0, "circle.cx")
        check_custom_obj_scene_num(cy, -100000.0, 100000.0, "circle.cy")
        check_custom_obj_scene_num(r, 0.0, 100000.0, "circle.r")
      }
      "line" => {
        guard fields.get("x1") is Some(x1) &&
          fields.get("y1") is Some(y1) &&
          fields.get("x2") is Some(x2) &&
          fields.get("y2") is Some(y2) else {
          @failure.reject(
            "invalid-operation", "vectorScene line requires x1, y1, x2, y2",
          )
        }
        check_custom_obj_scene_num(x1, -100000.0, 100000.0, "line.x1")
        check_custom_obj_scene_num(y1, -100000.0, 100000.0, "line.y1")
        check_custom_obj_scene_num(x2, -100000.0, 100000.0, "line.x2")
        check_custom_obj_scene_num(y2, -100000.0, 100000.0, "line.y2")
      }
      "path" => {
        guard fields.get("d") is Some(d) else {
          @failure.reject("invalid-operation", "vectorScene path requires d")
        }
        check_custom_obj_path_d(d)
      }
      "text" => {
        guard fields.get("text") is Some(String(text)) &&
          fields.get("x") is Some(x) &&
          fields.get("y") is Some(y) else {
          @failure.reject(
            "invalid-operation", "vectorScene text requires text, x, y",
          )
        }
        check_custom_obj_text_field(text, 2048, true, true, "text.text")
        check_custom_obj_scene_num(x, -100000.0, 100000.0, "text.x")
        check_custom_obj_scene_num(y, -100000.0, 100000.0, "text.y")
        if fields.get("fontSize") is Some(fs) {
          check_custom_obj_scene_num(fs, 0.1, 1000.0, "text.fontSize")
        }
        if fields.get("fontFamily") is Some(ff) {
          guard ff is String(name) && !name.is_empty() && name.length() <= 128 else {
            @failure.reject(
              "invalid-operation", "vectorScene text.fontFamily must be 1..128 chars",
            )
          }
          check_custom_obj_text_field(
            name, 128, false, false, "text.fontFamily",
          )
        }
      }
      "group" => {
        if fields.get("x") is Some(x) {
          check_custom_obj_scene_num(x, -100000.0, 100000.0, "group.x")
        }
        if fields.get("y") is Some(y) {
          check_custom_obj_scene_num(y, -100000.0, 100000.0, "group.y")
        }
        guard fields.get("children") is Some(Array(children)) else {
          @failure.reject(
            "invalid-operation", "vectorScene group requires children array",
          )
        }
        check_custom_obj_scene_ops(children, depth + 1, count)
      }
      _ => ()
    }
  }
}

///|
fn check_custom_obj_scene(scene : Json?) -> Unit raise @failure.Failure {
  guard scene is Some(value) else { return }
  let encoded = value.stringify()
  guard custom_obj_utf8_len(encoded) <= custom_obj_max_scene_bytes else {
    @failure.reject(
      "limit-exceeded", "vectorScene exceeds 131072 serialized bytes",
    )
  }
  guard @xml.valid_text(encoded) else {
    @failure.reject(
      "invalid-operation", "vectorScene contains invalid XML characters",
    )
  }
  guard value is Array(items) else {
    @failure.reject("invalid-operation", "vectorScene must be a JSON array")
  }
  let count : Ref[Int32] = { val: 0, }
  check_custom_obj_scene_ops(items, 1, count)
}
