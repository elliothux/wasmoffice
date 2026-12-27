///|
#derive(@json.FromJson)
priv struct ObjectFrameRequest {
  x : @common.RequestNumber
  y : @common.RequestNumber
  width : @common.RequestNumber
  height : @common.RequestNumber
}

///|
#derive(@json.FromJson)
priv struct HyperlinkEditRequest {
  link : @common.RequiredNullable[HyperlinkTargetRequest]
}

///|
#derive(@json.FromJson)
priv struct HyperlinkTargetRequest {
  kind : String
  target : String
}

///|
fn pptx_object_edit(
  inputs : @common.InputBytes,
  change : Json,
) -> @model.ObjectEdit raise @failure.Failure {
  let command : @common.ActionRequest = @common.request(change)
  let action = command.action
  match action {
    "tableStructure"
    | "tableRowHeight"
    | "tableColumnWidth"
    | "tableStyle"
    | "tableDirection"
    | "splitTableCell"
    | "fillTable"
    | "insertTable" => pptx_table_edit(action, change)
    "imageFill"
    | "imageFillMode"
    | "imageMode"
    | "imageTile"
    | "imageRotateWithShape"
    | "imageInsets"
    | "imageOpacity"
    | "replaceImage"
    | "imageCrop"
    | "imageCropShape"
    | "imageRecolor"
    | "insertImage" => pptx_image_edit(inputs, action, change)
    "insertMedia" | "fillMedia" => pptx_insert_media(inputs, action, change)
    "insertExternalMedia" | "fillExternalMedia" =>
      pptx_insert_external_media(inputs, action, change)
    "mediaPlayback" => pptx_media_playback(change)
    "graphicEffect" => pptx_graphic_effect(change)
    "insertChart" | "chartData" | "fillChart" | "chartWorkbook" =>
      pptx_chart_edit(action, change)
    "insert" | "insertPlaceholder" => pptx_insert_object(action, change)
    "insertCustomShape" => pptx_custom_shape_edit(change)
    "placeholder" => pptx_placeholder(change)
    "visibility" => {
      guard change is Object(fields) &&
        fields.length() == 4 &&
        fields.get("slide") is Some(String(slide)) &&
        !slide.is_empty() &&
        slide.length() <= 1024 &&
        fields.get("object") is Some(String(object)) &&
        !object.is_empty() &&
        object.length() <= 1024 &&
        fields.get("hidden") is Some(True | False) else {
        @failure.reject("invalid-operation", "Invalid PPTX object visibility")
      }
      @model.Visibility(slide, object, change is { "hidden": True, .. })
    }
    "delete" => @model.Remove
    "clearTextFormat" => @model.ClearTextFormat
    "clearParagraphFormat" => @model.ClearParagraphFormat
    "textFormat" => {
      let request : TextFormatEditRequest[TextFormatInput] = @common.request(
        change,
      )
      @model.TextFormat(request.format.value)
    }
    "textAlign" => {
      let request : TextAlignmentRequest = @common.request(change)
      @model.TextAlign(request.alignment)
    }
    "textParagraph" => {
      let request : TextFormatEditRequest[ParagraphFormatInput] = @common.request(
        change,
      )
      @model.TextParagraph(request.format.value)
    }
    "textInsets"
    | "textAnchor"
    | "textWrap"
    | "textFit"
    | "textUpright"
    | "textRotation"
    | "textDirection"
    | "textColumns" => pptx_text_frame(action, change)
    "lineEnd"
    | "strokeCap"
    | "strokeJoin"
    | "strokeDash"
    | "shapeAdjustment"
    | "shapeType"
    | "fill"
    | "stroke"
    | "fillOpacity"
    | "strokeOpacity" => pptx_shape_style(action, change)
    "insertConnector" | "connectorEndpoints" =>
      pptx_connector_edit(action, change)
    "insertDiagram" => pptx_diagram_edit(change)
    "diagramText" => {
      guard change is { "node": String(node), "text": String(text), .. } &&
        change is Object(fields) &&
        fields.length() == 3 else {
        @failure.reject("invalid-operation", "Invalid SmartArt label fields")
      }
      @model.DiagramText(node, text)
    }
    "diagramStructure" => {
      guard change
        is {
          "node": String(node),
          "operation": String(operation),
          "text": String(text),
          ..
        } &&
        change is Object(fields) &&
        fields.length() == 4 &&
        [
          "addSibling", "addChild", "delete", "moveEarlier", "moveLater", "promote",
          "demote",
        ].contains(operation) else {
        @failure.reject(
          "invalid-operation", "Invalid SmartArt structure fields",
        )
      }
      @model.DiagramStructure(node, operation, text)
    }
    "insertWordArt" => pptx_word_art_edit(change)
    "insertMath" | "appendMath" | "updateMath" | "deleteMath" =>
      pptx_math_edit(action, change)
    "hyperlink" => {
      let request : HyperlinkEditRequest = @common.request(change)
      match request.link.value {
        None => @model.Hyperlink("none", "")
        Some(link) => @model.Hyperlink(link.kind, link.target)
      }
    }
    "gradientFill" | "radialGradientFill" => pptx_gradient_edit(action, change)
    "group" => @model.Group
    "ungroup" => @model.Ungroup
    "mergeShapes" => {
      guard change is Object(fields) &&
        fields.length() == 2 &&
        fields.get("operation") is Some(String(operation)) else {
        @failure.reject("invalid-operation", "Invalid shape merge request")
      }
      @model.MergeShapes(
        match operation {
          "union" => Union
          "combine" => Combine
          "fragment" => Fragment
          "intersect" => Intersect
          "subtract" => Subtract
          _ =>
            @failure.reject(
              "invalid-operation", "Unknown shape merge operation",
            )
        },
      )
    }
    "duplicate" | "rotate" | "flip" | "layer" | "align" | "distribute" =>
      pptx_arrange(action, change)
    _ => @failure.reject("invalid-operation", "Unknown object edit")
  }
}

///|
fn pptx_custom_shape_num(
  fields : Map[String, Json],
  key : String,
) -> Double raise @failure.Failure {
  match fields.get(key) {
    Some(Number(n, ..)) if !n.is_nan() && !n.is_inf() => n
    _ =>
      @failure.reject(
        "invalid-operation",
        "Expected finite number field '\{key}'",
      )
  }
}

///|
fn pptx_custom_shape_command(
  value : Json,
) -> @model.CustomPathCommand raise @failure.Failure {
  guard value is Object(fields) && fields.get("op") is Some(String(op)) else {
    @failure.reject("invalid-operation", "Invalid custom path command")
  }
  match op {
    "moveTo" =>
      @model.MoveTo(
        pptx_custom_shape_num(fields, "x"),
        pptx_custom_shape_num(fields, "y"),
      )
    "lineTo" =>
      @model.LineTo(
        pptx_custom_shape_num(fields, "x"),
        pptx_custom_shape_num(fields, "y"),
      )
    "quadTo" =>
      @model.QuadTo(
        pptx_custom_shape_num(fields, "cx"),
        pptx_custom_shape_num(fields, "cy"),
        pptx_custom_shape_num(fields, "x"),
        pptx_custom_shape_num(fields, "y"),
      )
    "cubicTo" =>
      @model.CubicTo(
        pptx_custom_shape_num(fields, "c1x"),
        pptx_custom_shape_num(fields, "c1y"),
        pptx_custom_shape_num(fields, "c2x"),
        pptx_custom_shape_num(fields, "c2y"),
        pptx_custom_shape_num(fields, "x"),
        pptx_custom_shape_num(fields, "y"),
      )
    "close" => @model.Close
    _ => @failure.reject("invalid-operation", "Unknown custom path command")
  }
}

///|
fn pptx_custom_shape_edit(
  change : Json,
) -> @model.ObjectEdit raise @failure.Failure {
  guard change is Object(fields) &&
    fields.get("commands") is Some(Array(raw_commands)) &&
    raw_commands.length() <= 2048 else {
    @failure.reject("invalid-operation", "Invalid custom shape request")
  }
  let request : ObjectFrameRequest = @common.request(change)
  let path_width = pptx_custom_shape_num(fields, "pathWidth")
  let path_height = pptx_custom_shape_num(fields, "pathHeight")
  let text = match fields.get("text") {
    Some(String(s)) => s
    _ => ""
  }
  let commands : Array[@model.CustomPathCommand] = []
  for raw in raw_commands {
    commands.push(pptx_custom_shape_command(raw))
  }
  @model.InsertCustomShape(
    request.x.value,
    request.y.value,
    request.width.value,
    request.height.value,
    path_width,
    path_height,
    commands,
    text,
  )
}
