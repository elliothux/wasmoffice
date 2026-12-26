///|
#derive(@json.FromJson)
priv struct ImageInsetsRequest {
  insets : Array[@common.RequestNumber]
}

///|
#derive(@json.FromJson)
priv struct ImageModeRequest {
  mode : String
}

///|
#derive(@json.FromJson)
priv struct ImageOpacityRequest {
  opacity : @common.RequestNumber
}

///|
#derive(@json.FromJson)
priv struct ReplaceImageRequest {
  bytes : @common.RequestInt
  object : String
}

///|
#derive(@json.FromJson)
priv struct ImageCropRequest {
  resizeFrame : Bool?
  left : @common.RequestNumber
  top : @common.RequestNumber
  right : @common.RequestNumber
  bottom : @common.RequestNumber
}

///|
#derive(@json.FromJson)
priv struct InsertImageSvgRequest {
  svgBytes : @common.RequestInt?
}

///|
fn pptx_image_insets(change : Json) -> Array[Double] raise @failure.Failure {
  guard change is { "insets": Array(values), .. } && values.length() == 4 else {
    @failure.reject(
      "invalid-operation", "Four image destination insets are required",
    )
  }
  let command : ImageInsetsRequest = @common.request(change)
  command.insets.map(value => value.value)
}

///|
fn pptx_image_edit(
  inputs : @common.InputBytes,
  action : String,
  change : Json,
) -> @model.ObjectEdit raise @failure.Failure {
  match action {
    "imageFill" => {
      guard change is { "objects": objects, .. } else {
        @failure.reject(
          "invalid-operation", "A bounded object selection is required",
        )
      }
      let selection : ObjectSelectionRequest = @common.request(objects)
      let objects = selection.identities()
      let source : @common.BytesRequest = @common.request(change)
      let bytes = inputs.read(source.bytes, @model.ImageInputBytes)
      let request : ImageModeRequest = @common.request(change)
      @model.ImageFill(objects, bytes, request.mode)
    }
    "imageFillMode" | "imageMode" => {
      let request : ImageModeRequest = @common.request(change)
      if action == "imageFillMode" {
        @model.ImageFillMode(request.mode)
      } else {
        @model.ImageMode(request.mode)
      }
    }
    "imageTile" => pptx_image_tile(change)
    "imageRotateWithShape" => {
      guard change is { "value": True | False, .. } else {
        @failure.reject(
          "invalid-image-tile", "Image rotation with shape requires a boolean value",
        )
      }
      @model.ImageRotateWithShape(change is { "value": True, .. })
    }
    "imageInsets" => @model.ImageInsets(pptx_image_insets(change))
    "imageCropShape" => {
      guard change is Object(fields) &&
        fields.length() == 2 &&
        fields.get("preset") is Some(String(preset)) else {
        @failure.reject("invalid-operation", "Invalid picture crop shape")
      }
      @model.ImageCropShape(preset)
    }
    "imageRecolor" => {
      guard change is Object(fields) &&
        fields.length() == 2 &&
        fields.get("effects") is Some(Array(effects)) &&
        effects.length() <= 8 else {
        @failure.reject("invalid-operation", "Invalid picture recolor effects")
      }
      @model.ImageRecolor(effects.map(pptx_picture_effect))
    }
    "imageOpacity" => {
      let request : ImageOpacityRequest = @common.request(change)
      @model.ImageOpacity(request.opacity.value)
    }
    "replaceImage" => {
      let request : ReplaceImageRequest = @common.request(change)
      @model.ReplaceImage(
        request.object,
        inputs.read(request.bytes, @model.ImageInputBytes),
      )
    }
    "imageCrop" => {
      let request : ImageCropRequest = @common.request(change)
      if request.resizeFrame.unwrap_or(false) {
        @model.ImageFrameCrop([
          request.left.value,
          request.top.value,
          request.right.value,
          request.bottom.value,
        ])
      } else {
        @model.ImageCrop(
          request.left.value,
          request.top.value,
          request.right.value,
          request.bottom.value,
        )
      }
    }
    "insertImage" => {
      let source : @common.BytesRequest = @common.request(change)
      let bytes = inputs.read(source.bytes, @model.ImageInputBytes)
      let request : ObjectFrameRequest = @common.request(change)
      let svg_request : InsertImageSvgRequest = @common.request(change)
      match svg_request.svgBytes {
        Some(svg_slot) =>
          @model.InsertSvgImage(
            bytes,
            inputs.read(svg_slot, @model.ImageInputBytes),
            request.x.value,
            request.y.value,
            request.width.value,
            request.height.value,
          )
        None =>
          @model.InsertImage(
            bytes,
            request.x.value,
            request.y.value,
            request.width.value,
            request.height.value,
          )
      }
    }
    _ => @failure.reject("invalid-operation", "Unknown image edit")
  }
}

///|
fn pptx_picture_effect(
  value : Json,
) -> @model.PictureRecolor raise @failure.Failure {
  let whole = fn(
    value : Double,
    min : Double,
    max : Double,
  ) raise @failure.Failure {
    guard value >= min && value <= max && value == value.round() else {
      @failure.reject("invalid-operation", "Invalid picture effect parameter")
    }
    value.to_int()
  }
  match value {
    { "kind": String("grayscale"), .. } => @model.Grayscale
    {
      "kind": String("luminance"),
      "bright": Number(bright, ..),
      "contrast": Number(contrast, ..),
      ..
    } =>
      @model.Luminance(
        whole(bright, -100000, 100000),
        whole(contrast, -100000, 100000),
      )
    { "kind": String("bilevel"), "threshold": Number(threshold, ..), .. } =>
      @model.Bilevel(whole(threshold, 0, 100000))
    {
      "kind": String("duotone"),
      "dark": String(dark),
      "light": String(light),
      ..
    } => @model.Duotone(dark, light)
    _ => @failure.reject("invalid-operation", "Unknown picture recolor effect")
  }
}

///|
fn pptx_image_tile(change : Json) -> @model.ObjectEdit raise @failure.Failure {
  let field : @model.ImageTileField = match change {
    { "field": String("offsetX"), "value": Number(value, ..), .. } =>
      OffsetX(value)
    { "field": String("offsetY"), "value": Number(value, ..), .. } =>
      OffsetY(value)
    { "field": String("scaleX"), "value": Number(value, ..), .. } =>
      ScaleX(value)
    { "field": String("scaleY"), "value": Number(value, ..), .. } =>
      ScaleY(value)
    { "field": String("alignment"), "value": String(value), .. } =>
      Alignment(value)
    _ =>
      @failure.reject(
        "invalid-image-tile", "Image tile editing requires a known field and a value of the matching type",
      )
  }
  @model.ImageTile(field)
}
