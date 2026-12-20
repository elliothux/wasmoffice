///|
pub fn field_int(json : Json, key : String) -> Int32 raise @failure.Failure {
  guard json is Object(fields) &&
    fields.get(key) is Some(Number(value, ..)) &&
    value >= 0.0 &&
    value <= 2147483647.0 &&
    value == value.to_int().to_double() else {
    @failure.reject("invalid-operation", "Invalid i32 field: " + key)
  }
  value.to_int()
}

///|
pub fn field_string(json : Json, key : String) -> String raise @failure.Failure {
  guard json is Object(fields) && fields.get(key) is Some(String(value)) else {
    @failure.reject("invalid-operation", "Invalid string field: " + key)
  }
  value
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
#derive(ToJson)
priv struct SuccessResponse {
  ok : Bool
  value : Json
}

///|
#derive(ToJson)
priv struct ResponseError {
  code : String
  part : String
  offset : Int32
  message : String
}

///|
#derive(ToJson)
priv struct FailureResponse {
  ok : Bool
  error : ResponseError
}

///|
pub fn response(operation : () -> Json raise @failure.Failure) -> String {
  let result = try {
    let result : SuccessResponse = { ok: true, value: operation(), }
    ToJson::to_json(result)
  } catch {
    @failure.Failure(code~, part~, offset~, message~) => {
      let result : FailureResponse = {
        ok: false,
        error: { code, part, offset, message, },
      }
      ToJson::to_json(result)
    }
  }
  result.stringify()
}

///|
/// Wrap core-encoded JSON without parsing or serializing its payload again.
pub fn encoded_response(
  operation : () -> String raise @failure.Failure,
) -> String {
  try "{\"ok\":true,\"value\":" + operation() + "}" catch {
    @failure.Failure(..) as error => response(() => raise error)
  }
}

///|
pub fn parse_request(input : String) -> Json raise @failure.Failure {
  guard input.length() <= 100000000 else {
    @failure.reject("limit-exceeded", "ABI input exceeds budget")
  }
  @json.parse(input) catch {
    _ => @failure.reject("invalid-operation", "Invalid request JSON")
  }
}

///|
#derive(ToJson)
priv struct ArchiveBudgetResponse {
  fileBytes : Double
  entryBytes : Double
  totalBytes : Double
  retainedBytes : Int32
  entries : Int32
  xmlDepth : Int32
  outputBytes : Double
}

///|
/// JSON numbers are exact only through 2^53 - 1. Budgets stay inside that range.
fn assert_budget(value : Int64) -> Unit raise {
  let number = value.to_double()
  guard value >= 0L && number.to_int64() == value else {
    fail("Budget does not fit a JSON integer")
  }
}

///|
fn budget_number(value : Int64) -> Double {
  try! assert_budget(value)
  value.to_double()
}

///|
pub fn archive_budget(
  budget~ : @archive.Budget = @archive.Budget::default(),
) -> Json {
  let result : ArchiveBudgetResponse = {
    fileBytes: budget_number(budget.file_bytes),
    entryBytes: budget_number(budget.entry_bytes),
    totalBytes: budget_number(budget.total_bytes),
    retainedBytes: budget.retained_bytes,
    entries: budget.entries,
    xmlDepth: budget.xml_depth,
    outputBytes: budget_number(budget.output_bytes),
  }
  ToJson::to_json(result)
}
