///|
pub(all) enum ImageHeader {
  ImageDimensions(Int32, Int32, transpose~ : Bool, verified~ : Bool)
  ImageReadAt(Int64)
  ImageError(String)
}

///|
#derive(ToJson)
priv struct ImageDimensionsOutput {
  width : Int32
  height : Int32
  allowTranspose : Bool?
  coreVerified : Bool?
}

///|
pub impl ToJson for ImageHeader with fn to_json(self) {
  match self {
    ImageDimensions(width, height, transpose~, verified~) => {
      let value : ImageDimensionsOutput = {
        width,
        height,
        allowTranspose: if transpose {
          Some(true)
        } else {
          None
        },
        coreVerified: if verified {
          Some(true)
        } else {
          None
        },
      }
      ToJson::to_json(value)
    }
    ImageReadAt(offset) => { "nextOffset": offset.to_double() }
    ImageError(error) => { "error": error }
  }
}

///|
pub extend ImageHeader with ToJson::{to_json}

///|
#derive(ToJson)
priv struct RgbaImageOutput {
  kind : String
  key : String
  width : Int32
  height : Int32
  bytes : Int32
}

///|
#derive(ToJson)
priv struct EncodedImageOutput {
  kind : String
  key : String?
  bytes : Int32
  header : ImageHeader
}

///|
pub fn image_response(
  output : OutputBytes,
  source : Bytes,
  prepared : @layout.ImageResource?,
  verify? : (Bytes) -> Bool,
  identity? : String,
) -> Json {
  match prepared {
    Some(image) => {
      let value : RgbaImageOutput = {
        kind: "rgba",
        key: image.identity,
        width: image.width,
        height: image.height,
        bytes: output.add(image.rgba),
      }
      ToJson::to_json(value)
    }
    None => {
      let value : EncodedImageOutput = {
        kind: "encoded",
        key: identity,
        bytes: output.add(source),
        header: image_header_window(
          source,
          0L,
          source.length().to_int64(),
          office=true,
          verify?,
        ),
      }
      ToJson::to_json(value)
    }
  }
}

///|
pub fn image_header(source : Bytes) -> ImageHeader {
  image_header_window(source, 0L, source.length().to_int64())
}

///|
#derive(@json.FromJson)
priv struct OfficeUploadRequest {
  bytes : RequestInt
  verify : Bool?
}

///|
pub fn office_upload_header(
  inputs : InputBytes,
  input : Json,
  limit : Int32,
  verify : (Bytes) -> Bool,
) -> Json raise @failure.Failure {
  let command : OfficeUploadRequest = request(input)
  let bytes = inputs.read(command.bytes, limit)
  let verify = if command.verify == Some(true) { Some(verify) } else { None }
  image_header_window(
    bytes,
    0L,
    bytes.length().to_int64(),
    office=true,
    verify?,
  ).to_json()
}

///|
pub fn image_header_window(
  source : Bytes,
  offset : Int64,
  total : Int64,
  office~ : Bool = false,
  verify? : (Bytes) -> Bool,
) -> ImageHeader {
  let scan = @layout.raster_header_window(source, offset, total)
  if scan is @layout.RasterReadAt(next) {
    return ImageReadAt(next)
  }
  guard scan is @layout.RasterDimensions(kind, width, height) &&
    width > 0 &&
    height > 0 else {
    return ImageError("Unsupported or malformed raster image header")
  }
  ImageDimensions(
    width.to_int(),
    height.to_int(),
    transpose=office && (kind == "jpeg" || kind == "png" || kind == "webp"),
    verified=verify.map(check => check(source)).unwrap_or(false),
  )
}

///|
/// Return an encoded PNG `image_response` for a cached `bmp:` glyph key after
/// re-validating `FontBudget` and PNG `IHDR` bounds.
pub fn bitmap_glyph_response(
  output : OutputBytes,
  probe : @layout.TextProbe,
  key : String,
) -> Json raise @failure.Failure {
  match probe.validated_bitmap_glyph(key) {
    Ok(Some((_, _, png_bytes))) =>
      image_response(output, png_bytes, None, identity=key)
    Ok(None) =>
      @failure.reject("missing-image", "Unknown bitmap glyph key", part=key)
    Err(code) =>
      @failure.reject(
        code,
        "Bitmap glyph failed budget or PNG validation",
        part=key,
      )
  }
}
