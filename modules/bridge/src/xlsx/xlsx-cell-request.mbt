///|
fn xlsx_replacement_values(
  input : Json,
) -> Array[Array[String]] raise @failure.Failure {
  guard input is Array(rows) && rows.length() <= @model.RectangularEditCells else {
    @failure.reject(
      "invalid-operation", "Explicit rectangular values are required",
    )
  }
  let mut count = 0
  rows.map(row => {
    guard row is Array(fields) else {
      @failure.reject("invalid-operation", "Expected value row")
    }
    guard fields.length() <= @model.RectangularEditCells - count else {
      @failure.reject("limit-exceeded", "Edit cell count exceeds budget")
    }
    count += fields.length()
    @common.request(row)
  })
}

///|
fn find_options(options : @proto.XlsxFindOptions) -> @model.FindOptions {
  @model.FindOptions::new(
    matchCase=options.matchCase,
    wholeCell=options.wholeCell,
    formulas=options.formulas,
    workbook=options.workbook,
  )
}

///|
#derive(@json.FromJson)
priv struct FillPointRequest {
  x : @common.RequestNumber
  y : @common.RequestNumber
}

///|
#derive(@json.FromJson)
priv struct FillDirectionRequest {
  direction : String
}

///|
#derive(@json.FromJson)
priv struct FillModifierRequest {
  kind : String
  ctrl : Bool?
}

///|
priv struct FillTargetRequest {
  target : @model.FillTarget
  ctrl : Bool
}

///|
impl @json.FromJson for FillTargetRequest with fn from_json(input, path) {
  if input is { "ctrl": Null, .. } {
    raise @json.JsonDecodeError((path, "Fill control modifier must be boolean"))
  }
  let command : FillModifierRequest = @json.from_json(input, path~)
  let target = match command.kind {
    "point" => {
      let point : FillPointRequest = @json.from_json(input, path~)
      @model.FillPoint(point.x.value, point.y.value)
    }
    "direction" => {
      let direction : FillDirectionRequest = @json.from_json(input, path~)
      @model.FillDirection(direction.direction)
    }
    "adjacent" => @model.FillAdjacent
    _ => raise @json.JsonDecodeError((path, "Invalid fill target"))
  }
  { target, ctrl: command.ctrl.unwrap_or(false), }
}
