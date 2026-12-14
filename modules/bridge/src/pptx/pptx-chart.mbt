///|
#derive(@json.FromJson)
priv struct ChartEditRequest {
  kind : String
  title : String
  data : String
  holeSize : @common.RequestInt?
  legend : String?
}

///|
#derive(@json.FromJson)
priv struct ChartWorkbookRequest {
  sheet : String
  range : String
  values : Array[Array[String]]
}

///|
fn pptx_chart_edit(
  action : String,
  change : Json,
) -> @model.ObjectEdit raise @failure.Failure {
  if action == "chartWorkbook" {
    guard change is Object(fields) && fields.length() == 4 else {
      @failure.reject("invalid-operation", "Invalid chart workbook edit fields")
    }
    let request : ChartWorkbookRequest = @common.request(change)
    guard request.sheet.length() > 0 &&
      request.sheet.length() <= 31 &&
      request.range.length() > 0 &&
      request.range.length() <= 32 &&
      request.values.length() > 0 &&
      request.values.length() <= 256 &&
      request.values.all(row => row.length() > 0 && row.length() <= 32) &&
      request.values.fold(init=0, (total, row) => {
        row.fold(init=total, (sum, value) => sum + value.length())
      }) <=
      65536 else {
      @failure.reject(
        "limit-exceeded", "Chart workbook edit exceeds supported bounds",
      )
    }
    return @model.ChartWorkbook(request.sheet, request.range, request.values)
  }
  let insert = action == "insertChart"
  let keys = if insert {
    ["action", "kind", "title", "data", "x", "y", "width", "height"]
  } else {
    ["action", "kind", "title", "data"]
  }
  guard change is Object(fields) else {
    @failure.reject("invalid-operation", "Invalid chart edit fields")
  }
  for key in ["holeSize", "legend"] {
    if fields.get(key) is Some(value) {
      guard !(value is Null) else {
        @failure.reject("invalid-operation", "Chart option cannot be null")
      }
      keys.push(key)
    }
  }
  guard fields.length() == keys.length() &&
    fields.keys().all(key => keys.contains(key)) else {
    @failure.reject("invalid-operation", "Invalid chart edit fields")
  }
  let request : ChartEditRequest = @common.request(change)
  let hole_size = request.holeSize.map(value => value.value)
  if insert {
    let frame : ObjectFrameRequest = @common.request(change)
    @model.InsertChart(
      request.kind,
      request.title,
      request.data,
      frame.x.value,
      frame.y.value,
      frame.width.value,
      frame.height.value,
      hole_size,
      request.legend,
    )
  } else if action == "fillChart" {
    @model.FillChart(
      request.kind,
      request.title,
      request.data,
      hole_size,
      request.legend,
    )
  } else {
    @model.ChartData(
      request.kind,
      request.title,
      request.data,
      hole_size,
      request.legend,
    )
  }
}
