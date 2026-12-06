///|
#derive(@json.FromJson)
priv struct TextInsetsRequest {
  left : @common.RequestNumber?
  top : @common.RequestNumber?
  right : @common.RequestNumber?
  bottom : @common.RequestNumber?
}

///|
#derive(@json.FromJson)
priv struct TextAnchorRequest {
  anchor : String
}

///|
#derive(@json.FromJson)
priv struct TextWrapRequest {
  wrap : Bool
}

///|
#derive(@json.FromJson)
priv struct TextFitRequest {
  fit : String
}

///|
#derive(@json.FromJson)
priv struct TextUprightRequest {
  upright : Bool
}

///|
#derive(@json.FromJson)
priv struct TextDirectionRequest {
  direction : String
}

///|
#derive(@json.FromJson)
priv struct TextColumnsRequest {
  columns : @common.RequestInt?
  gap : @common.RequestNumber?
  rtl : Bool?
}

///|
fn check_text_frame_patch(
  input : Json,
  keys : Array[String],
  reason : String,
) -> Unit raise @failure.Failure {
  guard input is Object(fields) &&
    fields.length() > 1 &&
    fields
    .iter()
    .all(pair => {
      pair.0 == "action" || (keys.contains(pair.0) && !(pair.1 is Null))
    }) else {
    @failure.reject("invalid-operation", reason)
  }
}

///|
fn pptx_text_frame(
  action : String,
  change : Json,
) -> @model.ObjectEdit raise @failure.Failure {
  match action {
    "textInsets" => {
      check_text_frame_patch(
        change,
        ["left", "top", "right", "bottom"],
        "Invalid text inset fields",
      )
      let request : TextInsetsRequest = @common.request(change)
      let left = request.left.map(value => value.value)
      let top = request.top.map(value => value.value)
      let right = request.right.map(value => value.value)
      let bottom = request.bottom.map(value => value.value)
      match (left, top, right, bottom) {
        (Some(left), Some(top), Some(right), Some(bottom)) =>
          @model.TextInsets(left, top, right, bottom)
        _ => @model.TextInsetsPatch(left, top, right, bottom)
      }
    }
    "textAnchor" => {
      let request : TextAnchorRequest = @common.request(change)
      @model.TextAnchor(request.anchor)
    }
    "textWrap" => {
      let request : TextWrapRequest = @common.request(change)
      @model.TextWrap(request.wrap)
    }
    "textFit" => {
      let request : TextFitRequest = @common.request(change)
      @model.TextFit(request.fit)
    }
    "textUpright" => {
      guard change is Object(fields) && fields.length() == 2 else {
        @failure.reject("invalid-operation", "Invalid upright text fields")
      }
      let request : TextUprightRequest = @common.request(change)
      @model.TextUpright(request.upright)
    }
    "textRotation" => {
      guard change is Object(fields) && fields.length() == 2 else {
        @failure.reject("invalid-operation", "Invalid text rotation fields")
      }
      let request : RotationRequest = @common.request(change)
      @model.TextRotation(request.angle.value)
    }
    "textDirection" => {
      guard change is Object(fields) && fields.length() == 2 else {
        @failure.reject("invalid-operation", "Invalid text direction fields")
      }
      let request : TextDirectionRequest = @common.request(change)
      @model.TextDirection(request.direction)
    }
    "textColumns" => {
      check_text_frame_patch(
        change,
        ["columns", "gap", "rtl"],
        "Invalid text column fields",
      )
      let request : TextColumnsRequest = @common.request(change)
      let columns = request.columns.map(value => value.value)
      let gap = request.gap.map(value => value.value)
      match (columns, gap, request.rtl) {
        (Some(columns), Some(gap), Some(rtl)) =>
          @model.TextColumns(columns, gap, rtl)
        _ => @model.TextColumnsPatch(columns, gap, request.rtl)
      }
    }
    _ => @failure.reject("invalid-operation", "Unknown text frame action")
  }
}
