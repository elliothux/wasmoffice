///|
fn udf_hex_digits(bytes : FixedArray[Byte], limit : Int32) -> String {
  let digits = "0123456789abcdef"
  let out = StringBuilder()
  let count = bytes.length().min(limit)
  for i in 0..<count {
    let b = bytes[i].to_int()
    out.write_char(digits.get_char((b >> 4) & 0xf).unwrap())
    out.write_char(digits.get_char(b & 0xf).unwrap())
  }
  out.to_string()
}

///|
fn udf_sha256_hex(text : String, bytes_count~ : Int32 = 32) -> String {
  udf_hex_digits(@crypto.sha256(@utf8.encode(text)), bytes_count)
}

///|
fn udf_session_id(main : String, sheets : Array[Sheet]) -> String {
  let builder = StringBuilder()
  builder.write_string(main)
  for sheet in sheets {
    builder.write_char('|')
    builder.write_string(sheet.id)
    builder.write_char(':')
    builder.write_string(sheet.name)
  }
  "xlsx-udf-" + udf_sha256_hex(builder.to_string(), bytes_count=8)
}

///|
fn udf_value_bytes(value : Value) -> Int64 {
  match value {
    Blank => 16L
    Boolean(_) => 24L
    Number(_) => 32L
    Text(text) | Error(text) => 24L + text.length().to_int64() * 2L
  }
}

///|
fn udf_arg_bytes(arg : UdfArg) -> Int64 {
  match arg {
    ScalarArg(value) => udf_value_bytes(value)
    MatrixArg(_, _, cells) =>
      cells.fold(init=24L, (sum, cell) => sum + udf_value_bytes(cell))
  }
}

///|
fn udf_pending_call_bytes(call : UdfPendingCall) -> Int32 {
  let args_bytes = call.args.fold(init=0L, (sum, arg) => {
    sum + udf_arg_bytes(arg)
  })
  let meta = (call.call_id.length() +
    call.ns.length() +
    call.name.length() +
    call.version.length() +
    call.origin_cell.length() +
    call.sheet_id.length() +
    call.cache_key.length()).to_int64() *
    2L +
    128L
  (args_bytes + meta).min(2147483647L).to_int()
}

///|
fn udf_arg_to_json(arg : UdfArg) -> Json {
  match arg {
    ScalarArg(value) => { "kind": "scalar", "value": ToJson::to_json(value) }
    MatrixArg(rows, columns, cells) => {
      let matrix : Array[Json] = []
      for r in 0..<rows {
        let row : Array[Json] = []
        for c in 0..<columns {
          row.push(ToJson::to_json(cells[r * columns + c]))
        }
        matrix.push(Json::array(row))
      }
      { "kind": "matrix", "rows": Json::array(matrix) }
    }
  }
}

///|
fn udf_value_canonical(value : Value) -> String {
  match value {
    Blank => "b:"
    Boolean(flag) => if flag { "l:1" } else { "l:0" }
    Number(num) => {
      let normalized = if num == 0.0 { 0.0 } else { num }
      "n:" + normalized.to_string()
    }
    Text(text) => "s:\{text.length()}:" + text
    Error(code) => "e:" + code
  }
}

///|
fn udf_args_canonical(args : Array[UdfArg]) -> String {
  let out = StringBuilder()
  out.write_char('[')
  for i, arg in args {
    if i > 0 {
      out.write_char(',')
    }
    match arg {
      ScalarArg(value) => {
        out.write_string("S(")
        out.write_string(udf_value_canonical(value))
        out.write_char(')')
      }
      MatrixArg(rows, cols, cells) => {
        out.write_string("M(\{rows}x\{cols}:")
        for j, cell in cells {
          if j > 0 {
            out.write_char(';')
          }
          out.write_string(udf_value_canonical(cell))
        }
        out.write_char(')')
      }
    }
  }
  out.write_char(']')
  out.to_string()
}

///|
fn udf_deps_hash(
  sheets : Array[Sheet],
  values : Map[(Int32, Address), Value],
  dependencies : Array[Dependency],
  work : FormulaWork,
) -> String raise @failure.Failure {
  let items : Array[(Int32, Int32, Int32, String)] = []
  let seen : Set[(Int32, Int32, Int32)] = Set([])
  let mut cells_read = 0
  for dep in dependencies {
    let range = dep.range
    let area = (range.bottom - range.top + 1).to_int64() *
      (range.right - range.left + 1).to_int64()
    if area <= 256L {
      for row in range.top..<=range.bottom {
        for col in range.left..<=range.right {
          let key = (dep.sheet, row, col)
          if seen.contains(key) {
            continue
          }
          seen.insert(key)
          cells_read += 1
          guard cells_read <= UdfHardMaxInputCells else {
            @failure.reject(
              "limit-exceeded", "UDF dependency snapshot exceeds input cell budget",
            )
          }
          work.spend()
          let addr : Address = { row, column: col, }
          let value = values
            .get((dep.sheet, addr))
            .unwrap_or_else(() => {
              sheets[dep.sheet].cells
              .get(addr.name())
              .map(c => c.value)
              .unwrap_or(Blank)
            })
          items.push((dep.sheet, row, col, udf_value_canonical(value)))
        }
      }
    } else {
      // Enumerate only populated cells and computed values for very large ranges.
      for _, cell in sheets[dep.sheet].cells {
        if !range.contains(cell.address) {
          continue
        }
        let key = (dep.sheet, cell.address.row, cell.address.column)
        if seen.contains(key) {
          continue
        }
        seen.insert(key)
        cells_read += 1
        guard cells_read <= UdfHardMaxInputCells else {
          @failure.reject(
            "limit-exceeded", "UDF dependency snapshot exceeds input cell budget",
          )
        }
        work.spend()
        let value = values.get((dep.sheet, cell.address)).unwrap_or(cell.value)
        items.push(
          (
            dep.sheet,
            cell.address.row,
            cell.address.column,
            udf_value_canonical(value),
          ),
        )
      }
      for (s, addr), value in values {
        if s != dep.sheet || !range.contains(addr) {
          continue
        }
        let key = (s, addr.row, addr.column)
        if seen.contains(key) {
          continue
        }
        seen.insert(key)
        cells_read += 1
        guard cells_read <= UdfHardMaxInputCells else {
          @failure.reject(
            "limit-exceeded", "UDF dependency snapshot exceeds input cell budget",
          )
        }
        items.push((s, addr.row, addr.column, udf_value_canonical(value)))
      }
    }
  }
  items.sort_by((a, b) => (a.0, a.1, a.2).compare((b.0, b.1, b.2)))
  let builder = StringBuilder()
  for item in items {
    builder.write_string("\{item.0}!\{item.1},\{item.2}=\{item.3}|")
  }
  udf_sha256_hex(builder.to_string())
}

///|
fn udf_cache_key(
  qualified_upper : String,
  version : String,
  args : Array[UdfArg],
  deps_hash : String,
  policy : UdfCachePolicy,
) -> String {
  let builder = StringBuilder()
  builder.write_string(qualified_upper)
  builder.write_char('|')
  builder.write_string(version)
  builder.write_char('|')
  builder.write_string(udf_args_canonical(args))
  builder.write_char('|')
  builder.write_string(deps_hash)
  builder.write_char('|')
  builder.write_string(policy.modelConfigHash)
  builder.write_char('|')
  builder.write_string(policy.permissionScope)
  udf_sha256_hex(builder.to_string())
}

///|
fn udf_call_id(
  session_id : String,
  revision : Int32,
  generation : Int32,
  sheet_id : String,
  origin_cell : String,
  call_index : Int32,
  qualified_upper : String,
  version : String,
) -> String {
  let payload = "\{session_id}|\{revision}|\{generation}|\{sheet_id}|\{origin_cell}|\{call_index}|\{qualified_upper}|\{version}"
  "udf-" + udf_sha256_hex(payload, bytes_count=12)
}

///|
fn udf_result_to_formula_value(result : UdfResultValue) -> FormulaValue {
  match result {
    ScalarResult(value) => Scalar(formula_result(value))
    MatrixResult(rows) => {
      let height = rows.length()
      let width = rows[0].length()
      let cells : Array[Value] = []
      for row in rows {
        for cell in row {
          cells.push(formula_result(cell))
        }
      }
      Matrix({ rows: height, columns: width, cells, })
    }
  }
}

///|
fn udf_build_replay_maps(
  entries : Array[UdfReplayEntry]?,
  budgets : UdfBudgets,
) -> (Bool, Map[String, UdfResultValue], Map[String, UdfResultValue]) raise @failure.Failure {
  let by_call : Map[String, UdfResultValue] = Map([])
  let by_key : Map[String, UdfResultValue] = Map([])
  guard entries is Some(items) else { return (false, by_call, by_key) }
  guard items.length() <= UdfHardMaxReplayInputs else {
    @failure.reject(
      "limit-exceeded", "UDF replayUdfInputs exceeds maximum entry count",
    )
  }
  let mut total_bytes = 0L
  for item in items {
    let has_call = item.callId is Some(id) && !id.is_empty()
    let has_key = item.cacheKey is Some(key) && !key.is_empty()
    guard has_call || has_key else {
      @failure.reject(
        "invalid-operation", "UDF replay entry requires non-empty callId or cacheKey",
      )
    }
    let (_, bytes) = udf_validate_result(item.result, budgets)
    total_bytes += bytes
    guard total_bytes <= budgets.maxPendingBytes.to_int64() else {
      @failure.reject(
        "limit-exceeded", "UDF replayUdfInputs exceeds maxPendingBytes budget",
      )
    }
    if item.callId is Some(id) && !id.is_empty() {
      guard !by_call.contains(id) else {
        @failure.reject(
          "invalid-operation",
          "Duplicate callId in replayUdfInputs: " + id,
        )
      }
      by_call[id] = item.result
    }
    if item.cacheKey is Some(key) && !key.is_empty() {
      guard !by_key.contains(key) else {
        @failure.reject(
          "invalid-operation",
          "Duplicate cacheKey in replayUdfInputs: " + key,
        )
      }
      by_key[key] = item.result
    }
  }
  (true, by_call, by_key)
}

///|
fn Expression::collect_udf_specs(
  self : Expression,
  registry : UdfRegistry,
  out : Map[String, UdfFunctionSpec],
  depth : Int32,
) -> Unit {
  if depth > 64 {
    return
  }
  match self {
    Function(name, args) => {
      if registry.lookup(name) is Some(spec) {
        out[spec.qualified_upper()] = spec
      }
      for arg in args {
        arg.collect_udf_specs(registry, out, depth + 1)
      }
    }
    Invocation(callee, args) => {
      callee.collect_udf_specs(registry, out, depth + 1)
      for arg in args {
        arg.collect_udf_specs(registry, out, depth + 1)
      }
    }
    Unary(_, inner) => inner.collect_udf_specs(registry, out, depth + 1)
    Binary(_, left, right) => {
      left.collect_udf_specs(registry, out, depth + 1)
      right.collect_udf_specs(registry, out, depth + 1)
    }
    SheetSpan(_, _, inner) => inner.collect_udf_specs(registry, out, depth + 1)
    _ => ()
  }
}

///|
fn Expression::contains_any_udf(
  self : Expression,
  registry : UdfRegistry,
) -> Bool {
  if registry.is_empty() {
    return false
  }
  let found : Map[String, UdfFunctionSpec] = Map([])
  self.collect_udf_specs(registry, found, 0)
  !found.is_empty()
}

///|
/// Return `"valid-cache"`, `"stale-cache"`, `"uncalculated"`, or `None` for non-UDF cells.
pub fn Session::udf_cell_cache_state(
  self : Session,
  sheet_index : Int32,
  address : Address,
) -> String? raise @failure.Failure {
  let sheet = self.sheets[sheet_index]
  let cell = sheet.cells.get(address.name())
  let formula = cell.bind(c => c.formula)
  let cached_entry = self.udf.cell_cache.get((sheet.id, address))
  let mut uses_udf = cached_entry is Some(_)
  let expr = match formula {
    Some(source) => Some(parse_formula(source)) catch { _ => None }
    None => None
  }
  let called_specs : Map[String, UdfFunctionSpec] = Map([])
  if expr is Some(e) {
    e.collect_udf_specs(self.udf.registry, called_specs, 0)
    if !called_specs.is_empty() {
      uses_udf = true
    }
  }
  if !uses_udf {
    return None
  }
  let cell_value = cell.map(c => c.value).unwrap_or(Blank)
  let formula_source = formula.unwrap_or("")
  guard cached_entry is Some(entry) else {
    return Some(
      if cell_value == Blank {
        "uncalculated"
      } else {
        "stale-cache"
      },
    )
  }
  if entry.uncalculated {
    return Some("uncalculated")
  }
  if entry.formula_source != formula_source ||
    entry.model_config_hash != self.udf.policy.modelConfigHash ||
    entry.permission_scope != self.udf.policy.permissionScope ||
    entry.is_volatile {
    return Some("stale-cache")
  }
  if cell_value == Blank && entry.top_value != Blank {
    return Some("uncalculated")
  }
  if cell_value != entry.top_value {
    return Some("stale-cache")
  }
  // Every function used at evaluation time must remain registered at the same version.
  for info in entry.functions {
    let (qualified_upper, version, was_volatile, _) = info
    guard self.udf.registry.by_qualified.get(qualified_upper) is Some(spec) &&
      spec.version == version &&
      !was_volatile &&
      !spec.is_volatile else {
      return Some("stale-cache")
    }
  }
  if !called_specs.is_empty() && entry.functions.is_empty() {
    return Some("stale-cache")
  }
  // Recompute dependency hash to catch upstream value changes.
  if expr is Some(e) {
    let work = self.formula_work()
    let deps : Array[Dependency] = []
    let resolved_deps = try {
      e.dependencies(self.sheets, sheet_index, work, deps, 0)
      let current_values = self.calculation
        .map(c => c.values)
        .unwrap_or(Map([]))
      Some(udf_deps_hash(self.sheets, current_values, deps, work))
    } catch {
      _ => None
    }
    guard resolved_deps == Some(entry.deps_hash) else {
      return Some("stale-cache")
    }
  } else {
    return Some("stale-cache")
  }
  Some("valid-cache")
}

///|
/// Return the UDF cache state (`"valid-cache"`, `"stale-cache"`, `"uncalculated"`, or `None`) for a cell.
pub fn Session::udf_cell_status(
  self : Session,
  sheet : String,
  address : String,
) -> String? raise @failure.Failure {
  let index = self.sheet_index(sheet)
  self.udf_cell_cache_state(index, Address::parse(address))
}

///|
/// Apply host and per-function persistent cache policy to worksheet save replacements without mutating session state.
fn Session::udf_apply_save_policy(
  self : Session,
  replacements : Map[String, Bytes],
) -> Bool raise @failure.Failure {
  let mut modified = false
  for index, sheet in self.sheets {
    if sheet.deferred ||
      self.sheet_blocks_partial(sheet.id) ||
      self.is_sparse_sheet(sheet.id) ||
      sheet.is_chart() {
      continue
    }
    let strip_updates : Map[String, CellContent] = Map([])
    let strip_deletions : Set[String] = Set([])
    let shadow_ranges : Array[Range] = []
    for key, cell in sheet.cells {
      let cached = self.udf.cell_cache.get((sheet.id, cell.address))
      let mut is_udf = false
      let mut allow_persist = self.udf.policy.allowPersistentCache
      if cell.formula is Some(source) {
        let specs : Map[String, UdfFunctionSpec] = Map([])
        let expr = Some(parse_formula(source)) catch { _ => None }
        if expr is Some(e) {
          e.collect_udf_specs(self.udf.registry, specs, 0)
        }
        if !specs.is_empty() {
          is_udf = true
          for spec in specs.values() {
            if !spec.allowPersistentCache {
              allow_persist = false
            }
          }
        }
      }
      if cached is Some(entry) {
        is_udf = true
        if !entry.allow_persistent_cache {
          allow_persist = false
        }
        for info in entry.functions {
          match self.udf.registry.by_qualified.get(info.0) {
            Some(spec) =>
              if !spec.allowPersistentCache {
                allow_persist = false
              }
            None => if !info.3 { allow_persist = false }
          }
        }
      }
      if is_udf && !allow_persist {
        if cell.value != Blank || cell.dynamic_range is Some(_) {
          strip_updates[key] = {
            value: Blank,
            formula: cell.formula,
            keep_shared: false,
          }
        }
        if cell.array_range() is Some(range) {
          shadow_ranges.push(range)
        } else if self.calculation.bind(c => {
            c.spills.arrays.get((index, cell.address))
          })
          is Some(array) {
          shadow_ranges.push(array.footprint(cell.address))
        }
      }
    }
    for range in shadow_ranges {
      for row in range.top..<=range.bottom {
        for col in range.left..<=range.right {
          let addr : Address = { row, column: col, }
          let key = addr.name()
          if strip_updates.contains(key) {
            continue
          }
          if sheet.cells.get(key) is Some(shadow) && shadow.formula is None {
            strip_deletions.insert(key)
          }
        }
      }
    }
    if !strip_updates.is_empty() || !strip_deletions.is_empty() {
      let (stripped_doc, _) = sheet.prepare(
        strip_updates,
        deletions=strip_deletions,
      )
      replacements[sheet.id] = stripped_doc.bytes()
      modified = true
    }
  }
  modified
}
