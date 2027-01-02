///|
/// Structured JSON wire helpers and pure structural `CoreError` -> `ErrorCode` mapping.
/// Zero English substring guessing.

///|
pub fn[V] alloc_handle(map : Map[Int32, V], next_id : Ref[Int32]) -> Int32 {
  let start = if next_id.val <= 0 || next_id.val == 2147483647 {
    1
  } else {
    next_id.val
  }
  let mut id = start
  while map.contains(id) {
    id = if id == 2147483647 { 1 } else { id + 1 }
    if id == start {
      return -1
    }
  }
  next_id.val = if id == 2147483647 { 1 } else { id + 1 }
  id
}

///|
pub fn ok_json(value : Json) -> String {
  Json::object({ "ok": Json::boolean(true), "value": value }).stringify()
}

///|
pub fn ok_empty_json() -> String {
  ok_json(Json::object({}))
}

///|
pub fn response_is_ok(raw : String) -> Bool {
  let parsed = @json.parse(raw) catch { _ => return false }
  match parsed {
    Object(obj) => obj.get("ok") is Some(True)
    _ => false
  }
}

///|
pub fn err_json(code : ErrorCode, message : String, details? : Json) -> String {
  let err_obj : Map[String, Json] = {
    "code": Json::string(code.wire_name()),
    "message": Json::string(message),
  }
  if details is Some(d) {
    err_obj["details"] = d
  }
  Json::object({ "ok": Json::boolean(false), "error": Json::object(err_obj) }).stringify()
}

///|
pub fn core_error_code(err : @base.CoreError) -> ErrorCode {
  match err {
    @base.PermissionDenied(..) => PermissionDenied
    @base.Cancelled(..) => Cancelled
    @base.VersionMismatch(..) => VersionMismatch
    @base.CandidateConflict(..) | @base.ReplayMismatch(..) => StaleSnapshot
    @base.ClosedSession(..) => ClosedSession
    @base.InvalidTarget(..) | @base.InvalidAnchor(..) | @base.OutOfBounds(..) =>
      InvalidTarget
    @base.BudgetExceeded(..) | @base.ResourceViolation(..) => ResourceLimit
    @base.CorruptFormat(..) => Corruption
    @base.UnsupportedConstruct(..) => UnsupportedConstruct
    @base.IoError(..) => IoError
  }
}

///|
pub fn core_error_message(err : @base.CoreError) -> String {
  match err {
    @base.PermissionDenied(detail~, ..) => detail
    @base.Cancelled(reason~) => reason
    @base.VersionMismatch(reason~, ..) => reason
    @base.CandidateConflict(reason~, ..) => reason
    @base.ReplayMismatch(reason~) => reason
    @base.ClosedSession(reason~) => reason
    @base.InvalidTarget(reason~) => reason
    @base.InvalidAnchor(reason~, ..) => reason
    @base.OutOfBounds(index~, len~) =>
      "index \{index} out of bounds (len \{len})"
    @base.BudgetExceeded(kind~, actual~, limit~) =>
      "budget exceeded for \{kind}: \{actual} > \{limit}"
    @base.ResourceViolation(reason~, ..) => reason
    @base.CorruptFormat(reason~, ..) => reason
    @base.UnsupportedConstruct(reason~) => reason
    @base.IoError(reason~) => reason
  }
}

///|
pub fn core_error_json(err : @base.CoreError) -> String {
  err_json(core_error_code(err), core_error_message(err))
}

///|
pub fn parse_command_request(
  raw : String,
) -> Result[(String, Map[String, Json]), String] {
  let parsed = @json.parse(raw) catch {
    e => return Err("invalid JSON request: \{e}")
  }
  guard parsed is Object(obj) else {
    return Err("request root must be a JSON object")
  }
  guard obj.get("command") is Some(String(cmd)) && !cmd.is_empty() else {
    return Err("request requires non-empty string field 'command'")
  }
  Ok((cmd, obj))
}

///|
pub fn require_string(
  obj : Map[String, Json],
  key : String,
) -> Result[String, String] {
  match obj.get(key) {
    Some(String(s)) => Ok(s)
    Some(_) => Err("field '\{key}' must be a string")
    None => Err("missing required string field '\{key}'")
  }
}

///|
pub fn opt_string(
  obj : Map[String, Json],
  key : String,
) -> Result[String?, String] {
  match obj.get(key) {
    None | Some(Null) => Ok(None)
    Some(String(s)) => Ok(Some(s))
    Some(_) => Err("field '\{key}' must be a string")
  }
}

///|
pub fn require_int32(
  obj : Map[String, Json],
  key : String,
) -> Result[Int32, String] {
  match obj.get(key) {
    Some(Number(n, ..)) => {
      let v = n.to_int()
      if v.to_double() != n {
        return Err("field '\{key}' must be a 32-bit integer")
      }
      Ok(v)
    }
    Some(_) => Err("field '\{key}' must be an integer")
    None => Err("missing required integer field '\{key}'")
  }
}

///|
pub fn opt_int32(
  obj : Map[String, Json],
  key : String,
) -> Result[Int32?, String] {
  match obj.get(key) {
    None | Some(Null) => Ok(None)
    Some(Number(n, ..)) => {
      let v = n.to_int()
      if v.to_double() != n {
        return Err("field '\{key}' must be a 32-bit integer")
      }
      Ok(Some(v))
    }
    Some(_) => Err("field '\{key}' must be an integer")
  }
}

///|
pub fn opt_uint32(
  obj : Map[String, Json],
  key : String,
) -> Result[UInt32?, String] {
  match opt_uint64(obj, key) {
    Err(msg) => Err(msg)
    Ok(None) => Ok(None)
    Ok(Some(v)) =>
      if v > 4294967295UL {
        Err("field '\{key}' exceeds UInt32 range")
      } else {
        Ok(Some(v.to_uint()))
      }
  }
}

///|
pub fn require_uint32(
  obj : Map[String, Json],
  key : String,
) -> Result[UInt32, String] {
  match opt_uint32(obj, key) {
    Err(msg) => Err(msg)
    Ok(Some(v)) => Ok(v)
    Ok(None) => Err("missing required uint32 field '\{key}'")
  }
}

///|
pub fn parse_decimal_uint64(raw : String) -> Result[UInt64, String] {
  if raw.is_empty() {
    return Err("empty unsigned integer string")
  }
  let max_u64 = 0xFFFF_FFFF_FFFF_FFFFUL
  let max_div10 = max_u64 / 10UL
  let max_mod10 = max_u64 % 10UL
  let mut acc = 0UL
  for i in 0..<raw.length() {
    let cu = raw.code_unit_at(i).to_int()
    if cu < 48 || cu > 57 {
      return Err("invalid unsigned integer: '\{raw}'")
    }
    let d = (cu - 48).to_uint64()
    if acc > max_div10 || (acc == max_div10 && d > max_mod10) {
      return Err("unsigned integer overflow: '\{raw}'")
    }
    acc = acc * 10UL + d
  }
  Ok(acc)
}

///|
pub fn opt_uint64(
  obj : Map[String, Json],
  key : String,
) -> Result[UInt64?, String] {
  match obj.get(key) {
    None | Some(Null) => Ok(None)
    Some(String(s)) =>
      match parse_decimal_uint64(s) {
        Ok(v) => Ok(Some(v))
        Err(msg) => Err("field '\{key}': \{msg}")
      }
    Some(Number(n, ..)) => {
      if n.is_nan() || n.is_inf() || n < 0.0 || n > 9007199254740991.0 {
        return Err(
          "field '\{key}' must be a safe non-negative integer or decimal string",
        )
      }
      let v = n.to_uint64()
      if v.to_double() != n {
        return Err("field '\{key}' must be an integer")
      }
      Ok(Some(v))
    }
    Some(_) => Err("field '\{key}' must be an integer or decimal string")
  }
}

///|
pub fn require_uint64(
  obj : Map[String, Json],
  key : String,
) -> Result[UInt64, String] {
  match opt_uint64(obj, key) {
    Err(msg) => Err(msg)
    Ok(Some(v)) => Ok(v)
    Ok(None) => Err("missing required uint64 field '\{key}'")
  }
}

///|
pub fn require_double(
  obj : Map[String, Json],
  key : String,
) -> Result[Double, String] {
  match obj.get(key) {
    Some(Number(n, ..)) =>
      if n.is_nan() || n.is_inf() {
        Err("field '\{key}' must be finite")
      } else {
        Ok(n)
      }
    Some(_) => Err("field '\{key}' must be a number")
    None => Err("missing required number field '\{key}'")
  }
}

///|
pub fn opt_double(
  obj : Map[String, Json],
  key : String,
) -> Result[Double?, String] {
  match obj.get(key) {
    None | Some(Null) => Ok(None)
    Some(Number(n, ..)) =>
      if n.is_nan() || n.is_inf() {
        Err("field '\{key}' must be finite")
      } else {
        Ok(Some(n))
      }
    Some(_) => Err("field '\{key}' must be a number")
  }
}

///|
pub fn parse_decimal_int64(raw : String) -> Result[Int64, String] {
  if raw.is_empty() {
    return Err("empty integer string")
  }
  let negative = raw.code_unit_at(0).to_int() == 45
  let start = if negative { 1 } else { 0 }
  if start >= raw.length() {
    return Err("invalid integer: '\{raw}'")
  }
  let mag_limit = if negative {
    0x8000_0000_0000_0000UL
  } else {
    0x7FFF_FFFF_FFFF_FFFFUL
  }
  let max_div10 = mag_limit / 10UL
  let max_mod10 = mag_limit % 10UL
  let mut acc = 0UL
  for i in start..<raw.length() {
    let cu = raw.code_unit_at(i).to_int()
    if cu < 48 || cu > 57 {
      return Err("invalid integer: '\{raw}'")
    }
    let d = (cu - 48).to_uint64()
    if acc > max_div10 || (acc == max_div10 && d > max_mod10) {
      return Err("integer overflow: '\{raw}'")
    }
    acc = acc * 10UL + d
  }
  if negative {
    if acc == 0x8000_0000_0000_0000UL {
      Ok(-9223372036854775808L)
    } else {
      Ok(-acc.reinterpret_as_int64())
    }
  } else {
    Ok(acc.reinterpret_as_int64())
  }
}

///|
pub fn require_int64(
  obj : Map[String, Json],
  key : String,
) -> Result[Int64, String] {
  match obj.get(key) {
    Some(String(s)) =>
      match parse_decimal_int64(s) {
        Ok(v) => Ok(v)
        Err(msg) => Err("field '\{key}': \{msg}")
      }
    Some(Number(n, ..)) => {
      if n.is_nan() ||
        n.is_inf() ||
        n < -9007199254740991.0 ||
        n > 9007199254740991.0 {
        return Err(
          "field '\{key}' must be a safe integer or decimal int64 string",
        )
      }
      let v = n.to_int64()
      if v.to_double() != n {
        return Err("field '\{key}' must be an integer")
      }
      Ok(v)
    }
    Some(_) => Err("field '\{key}' must be an integer or decimal string")
    None => Err("missing required int64 field '\{key}'")
  }
}

///|
pub fn require_bool(
  obj : Map[String, Json],
  key : String,
) -> Result[Bool, String] {
  match opt_bool(obj, key) {
    Err(msg) => Err(msg)
    Ok(Some(b)) => Ok(b)
    Ok(None) => Err("missing required boolean field '\{key}'")
  }
}

///|
pub fn opt_bool(obj : Map[String, Json], key : String) -> Result[Bool?, String] {
  match obj.get(key) {
    None | Some(Null) => Ok(None)
    Some(True) => Ok(Some(true))
    Some(False) => Ok(Some(false))
    Some(_) => Err("field '\{key}' must be a boolean")
  }
}

///|
pub fn require_uint64_array(
  obj : Map[String, Json],
  key : String,
) -> Result[Array[UInt64], String] {
  match obj.get(key) {
    Some(Array(items)) => {
      let out : Array[UInt64] = []
      for item in items {
        match item {
          String(s) =>
            match parse_decimal_uint64(s) {
              Ok(v) => out.push(v)
              Err(msg) => return Err("field '\{key}': \{msg}")
            }
          Number(n, ..) => {
            if n.is_nan() || n.is_inf() || n < 0.0 || n > 9007199254740991.0 {
              return Err(
                "field '\{key}' elements must be safe unsigned integers or decimal strings",
              )
            }
            let v = n.to_uint64()
            if v.to_double() != n {
              return Err("field '\{key}' elements must be integers")
            }
            out.push(v)
          }
          _ =>
            return Err(
              "field '\{key}' must contain only unsigned integers or decimal strings",
            )
        }
      }
      Ok(out)
    }
    Some(_) => Err("field '\{key}' must be an array")
    None => Err("missing required array field '\{key}'")
  }
}

///|
pub fn require_string_array(
  obj : Map[String, Json],
  key : String,
) -> Result[Array[String], String] {
  match obj.get(key) {
    Some(Array(items)) => {
      let out : Array[String] = []
      for item in items {
        guard item is String(s) else {
          return Err("field '\{key}' must contain only strings")
        }
        out.push(s)
      }
      Ok(out)
    }
    Some(_) => Err("field '\{key}' must be a string array")
    None => Err("missing required string array field '\{key}'")
  }
}

///|
pub fn opt_permissions(
  obj : Map[String, Json],
  key : String,
) -> Result[@base.PermissionSet, String] {
  match obj.get(key) {
    None | Some(Null) => Ok(@base.PermissionSet::all())
    Some(Array(items)) => {
      let perms : Array[@base.Permission] = []
      for item in items {
        guard item is String(name) else {
          return Err("field '\{key}' must contain only permission strings")
        }
        let perm = if name == PERM_READ {
          @base.Permission::Read
        } else if name == PERM_EDIT_CONTENT {
          @base.Permission::EditContent
        } else if name == PERM_EDIT_STRUCTURE {
          @base.Permission::EditStructure
        } else if name == PERM_MANAGE_RESOURCES {
          @base.Permission::ManageResources
        } else if name == PERM_EXPORT_RESOURCES {
          @base.Permission::ExportResources
        } else {
          return Err("unknown permission flag: '\{name}'")
        }
        perms.push(perm)
      }
      Ok(@base.PermissionSet::from_array(perms))
    }
    Some(_) => Err("field '\{key}' must be an array of permission strings")
  }
}

///|
pub fn effective_perms(
  base : @base.PermissionSet,
  obj : Map[String, Json],
) -> Result[@base.PermissionSet, String] {
  match obj.get("permissions") {
    None | Some(Null) => Ok(base)
    _ =>
      match opt_permissions(obj, "permissions") {
        Err(msg) => Err(msg)
        Ok(req) => {
          let perms : Array[@base.Permission] = []
          for
            p in [
              @base.Permission::Read,
              @base.Permission::EditContent,
              @base.Permission::EditStructure,
              @base.Permission::ManageResources,
              @base.Permission::ExportResources,
            ] {
            if base.allows(p) && req.allows(p) {
              perms.push(p)
            }
          }
          Ok(@base.PermissionSet::from_array(perms))
        }
      }
  }
}

///|
fn min_i32(a : Int32, b : Int32) -> Int32 {
  if a < b {
    a
  } else {
    b
  }
}

///|
pub fn effective_budget(
  base : @base.Budget?,
  obj : Map[String, Json],
  key~ : String = "budget",
) -> Result[@base.Budget?, String] {
  match opt_budget(obj, key) {
    Err(msg) => Err(msg)
    Ok(None) => Ok(base)
    Ok(Some(op)) =>
      match base {
        None => Ok(Some(op))
        Some(b) => {
          let merged = @base.Budget::new(
            max_ops=min_i32(b.max_ops(), op.max_ops()),
            max_nodes=min_i32(b.max_nodes(), op.max_nodes()),
            max_bytes=min_i32(b.max_bytes(), op.max_bytes()),
            max_resources=min_i32(b.max_resources(), op.max_resources()),
          ) catch {
            err => return Err(core_error_message(err))
          }
          Ok(Some(merged))
        }
      }
  }
}

///|
pub fn opt_budget(
  obj : Map[String, Json],
  key : String,
) -> Result[@base.Budget?, String] {
  match obj.get(key) {
    None | Some(Null) => Ok(None)
    Some(Object(b)) => {
      let default_limit = 2147483647
      let max_ops = match opt_int32(b, "maxOps") {
        Ok(Some(v)) => v
        Ok(None) => default_limit
        Err(msg) => return Err(msg)
      }
      let max_nodes = match opt_int32(b, "maxNodes") {
        Ok(Some(v)) => v
        Ok(None) => default_limit
        Err(msg) => return Err(msg)
      }
      let max_bytes = match opt_int32(b, "maxBytes") {
        Ok(Some(v)) => v
        Ok(None) => default_limit
        Err(msg) => return Err(msg)
      }
      let max_resources = match opt_int32(b, "maxResources") {
        Ok(Some(v)) => v
        Ok(None) => default_limit
        Err(msg) => return Err(msg)
      }
      let budget = @base.Budget::new(
        max_ops~,
        max_nodes~,
        max_bytes~,
        max_resources~,
      ) catch {
        err => return Err(core_error_message(err))
      }
      Ok(Some(budget))
    }
    Some(_) => Err("field '\{key}' must be an object")
  }
}

///|
pub fn opt_cancel(
  cancels : CancelRegistry,
  obj : Map[String, Json],
) -> Result[@base.CancellationToken, String] {
  match opt_int32(obj, "cancelId") {
    Err(msg) => Err(msg)
    Ok(None) => Ok(@base.CancellationToken::new())
    Ok(Some(id)) => cancels.resolve(id)
  }
}

///|
pub fn opt_input_bytes(
  inputs : InputList,
  obj : Map[String, Json],
  key : String,
) -> Result[Bytes, String] {
  let slot = match opt_int32(obj, key) {
    Err(msg) => return Err(msg)
    Ok(Some(s)) => s
    Ok(None) => 0
  }
  match inputs.get(slot) {
    Some(bytes) => Ok(bytes)
    None => Err("missing binary input at slot \{slot}")
  }
}

///|
pub fn u64_json(value : UInt64) -> Json {
  Json::string(value.to_string())
}

///|
pub fn u32_json(value : UInt32) -> Json {
  Json::number(value.to_double())
}

///|
pub fn i32_json(value : Int32) -> Json {
  Json::number(value.to_double())
}

///|
pub fn opt_u64_json(value : UInt64?) -> Json {
  match value {
    Some(v) => u64_json(v)
    None => Json::null()
  }
}

///|
pub fn opt_str_json(value : String?) -> Json {
  match value {
    Some(v) => Json::string(v)
    None => Json::null()
  }
}

///|
pub fn opt_i32_json(value : Int32?) -> Json {
  match value {
    Some(v) => i32_json(v)
    None => Json::null()
  }
}
