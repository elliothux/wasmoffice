///|
pub(all) enum ImageTileField {
  OffsetX(Double)
  OffsetY(Double)
  ScaleX(Double)
  ScaleY(Double)
  Alignment(String)
}

///|
let image_tile_limit_message = "Slide image tiles exceed 65536"

///|
let image_tile_bounds_message = "Image tiles exceed drawing bounds"

///|
fn valid_image_tile_alignment(value : String) -> Bool {
  ["tl", "t", "tr", "l", "ctr", "r", "bl", "b", "br"].contains(value)
}

///|
#derive(ToJson)
priv struct QueryImageTile {
  offsetX : Double
  offsetY : Double
  scaleX : Double
  scaleY : Double
  alignment : String
}

///|
fn ImageTile::query(self : ImageTile) -> QueryImageTile {
  {
    offsetX: self.tx / 12700,
    offsetY: self.ty / 12700,
    scaleX: self.sx / 1000,
    scaleY: self.sy / 1000,
    alignment: self.align,
  }
}

///|
fn image_tile_number(
  value : Double,
  offset : Bool,
) -> Double raise @failure.Failure {
  if offset {
    guard value >= -14400 && value <= 14400 else {
      @failure.reject(
        "invalid-image-tile", "Image tile offset must be between -14400 and 14400 points",
      )
    }
    (value * 12700).round()
  } else {
    guard value >= 0.001 && value <= 100000 else {
      @failure.reject(
        "invalid-image-tile", "Image tile scale must be between 0.001 and 100000 percent",
      )
    }
    (value * 1000).round()
  }
}

///|
fn Session::editable_local_image_fill(
  self : Session,
  object : Object,
) -> Ref raise @failure.Failure {
  if object.kind == "image" {
    let reason = self.image_mode_reason(object)
    guard reason.is_empty() else {
      @failure.reject("invalid-image-tile", reason)
    }
    object.source.child("blipFill", uri=presentation_uri).unwrap()
  } else {
    let reason = self.image_fill_reason(object)
    guard reason.is_empty() else {
      @failure.reject("invalid-image-tile", reason)
    }
    guard object.local_image_fill() is Some(fill) else {
      @failure.reject(
        "invalid-image-tile", "Image tile or rotation editing requires a local shape image fill",
      )
    }
    fill
  }
}

///|
fn Session::set_image_tile(
  self : Session,
  field : ImageTileField,
) -> Json raise @failure.Failure {
  if field is Alignment(value) {
    guard valid_image_tile_alignment(value) else {
      @failure.reject("invalid-image-tile", "Unknown image tile alignment")
    }
  }
  self.edit_local_image_fills((object, fill) => {
    guard object.tile is Some(tile) && fill.child("tile") is Some(source) else {
      @failure.reject(
        "invalid-image-tile", "Image tile editing requires a tiled image",
      )
    }
    let (attribute, previous, value) = match field {
      OffsetX(value) => ("tx", tile.tx, image_tile_number(value, true))
      OffsetY(value) => ("ty", tile.ty, image_tile_number(value, true))
      ScaleX(value) => ("sx", tile.sx, image_tile_number(value, false))
      ScaleY(value) => ("sy", tile.sy, image_tile_number(value, false))
      Alignment(value) =>
        return if tile.align == value {
          None
        } else {
          Some(attribute_change(source, "algn", value))
        }
    }
    if previous == value {
      None
    } else {
      Some(attribute_change(source, attribute, value.to_int64().to_string()))
    }
  })
}

///|
fn Session::edit_local_image_fills(
  self : Session,
  change : (Object, Ref) -> @xml.SourceChange? raise @failure.Failure,
) -> Json raise @failure.Failure {
  let original = self.current()
  guard original.read_only.is_empty() else {
    @failure.reject("invalid-image-tile", original.read_only)
  }
  guard self.selection.mode == "object" && !self.selection.objects.is_empty() else {
    @failure.reject(
      "invalid-image-tile", "Select pictures or image-filled shapes",
    )
  }
  let changes : Array[@xml.SourceChange] = []
  let edited : Array[String] = []
  for id in self.selection.objects {
    let object = original.object(id)
    let fill = self.editable_local_image_fill(object)
    if change(object, fill) is Some(edit) {
      changes.push(edit)
      edited.push(id)
    }
  }
  if changes.is_empty() {
    return self.query()
  }
  let (candidate, edit) = (fn() raise @failure.Failure {
    let (candidate, edit) = self.prepare(original, changes)
    for id in edited {
      let object = candidate.object(id)
      guard object.diagnostic.is_empty() else {
        let message = object.diagnostic
        @failure.reject(
          if message == "Cropped picture exceeds drawing bounds" ||
            message == "Image fill exceeds the page coordinate budget" {
            "invalid-image-tile"
          } else {
            "protected-content"
          },
          message,
        )
      }
      if !object.image_rotates_with_shape() && object.geometry is Some(geometry) {
        ignore(object.image_paint_frame(geometry))
      }
    }
    (candidate, edit)
  })() catch {
    @failure.Failure(code="limit-exceeded", part~, offset~, message~) if message ==
      image_tile_limit_message ||
      message == image_tile_bounds_message ||
      message == "Cropped picture exceeds drawing bounds" =>
      @failure.reject("invalid-image-tile", message, part~, offset~)
    @failure.Failure(
      code="invalid-transform",
      part~,
      offset~,
      message="Image fill exceeds the page coordinate budget",
    ) =>
      @failure.reject(
        "invalid-image-tile",
        "Image fill exceeds the page coordinate budget",
        part~,
        offset~,
      )
    error => raise error
  }
  self.commit(candidate, edit, self.selection)
  self.query()
}
