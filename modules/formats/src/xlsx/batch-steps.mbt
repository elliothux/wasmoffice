///|
fn xlsx_batch_is_allowed_op(op : String) -> Bool {
  match op {
    "setXlsxCell"
    | "clearXlsxCells"
    | "formatXlsxCells"
    | "setXlsxNumberFormat"
    | "setXlsxBorders"
    | "mergeXlsxCells"
    | "unmergeXlsxCells"
    | "setXlsxRowHeight"
    | "setXlsxColumnWidth"
    | "insertXlsxRows"
    | "deleteXlsxRows"
    | "insertXlsxColumns"
    | "deleteXlsxColumns"
    | "setXlsxNote"
    | "setXlsxHyperlink"
    | "setXlsxValidation" => true
    _ => false
  }
}

///|
fn xlsx_batch_req_string(
  obj : Map[String, Json],
  key : String,
  part : String,
) -> String raise @failure.Failure {
  guard obj.get(key) is Some(String(value)) else {
    @failure.reject(
      "invalid-operation",
      "Expected string field '\{key}'",
      part="\{part}.\{key}",
    )
  }
  value
}

///|
fn xlsx_batch_opt_string(
  obj : Map[String, Json],
  key : String,
  part : String,
) -> String? raise @failure.Failure {
  match obj.get(key) {
    None | Some(Null) => None
    Some(String(value)) => Some(value)
    _ =>
      @failure.reject(
        "invalid-operation",
        "Expected string or null field '\{key}'",
        part="\{part}.\{key}",
      )
  }
}

///|
fn xlsx_batch_req_int(
  obj : Map[String, Json],
  key : String,
  part : String,
) -> Int32 raise @failure.Failure {
  guard obj.get(key) is Some(Number(v, ..)) &&
    !v.is_nan() &&
    !v.is_inf() &&
    v.floor() == v &&
    v >= -2147483648.0 &&
    v <= 2147483647.0 else {
    @failure.reject(
      "invalid-operation",
      "Expected integer field '\{key}'",
      part="\{part}.\{key}",
    )
  }
  v.to_int()
}

///|
fn xlsx_batch_opt_int(
  obj : Map[String, Json],
  key : String,
  fallback : Int32,
  part : String,
) -> Int32 raise @failure.Failure {
  match obj.get(key) {
    None | Some(Null) => fallback
    Some(_) => xlsx_batch_req_int(obj, key, part)
  }
}

///|
fn xlsx_batch_req_double(
  obj : Map[String, Json],
  key : String,
  part : String,
) -> Double raise @failure.Failure {
  guard obj.get(key) is Some(Number(v, ..)) && !v.is_nan() && !v.is_inf() else {
    @failure.reject(
      "invalid-operation",
      "Expected finite number field '\{key}'",
      part="\{part}.\{key}",
    )
  }
  v
}

///|
fn xlsx_batch_opt_bool(
  obj : Map[String, Json],
  key : String,
  fallback : Bool,
  part : String,
) -> Bool raise @failure.Failure {
  match obj.get(key) {
    None | Some(Null) => fallback
    Some(True) => true
    Some(False) => false
    _ =>
      @failure.reject(
        "invalid-operation",
        "Expected boolean field '\{key}'",
        part="\{part}.\{key}",
      )
  }
}

///|
fn xlsx_batch_cell_text(
  obj : Map[String, Json],
  part : String,
) -> String raise @failure.Failure {
  match obj.get("value") {
    Some(String(s)) => s
    Some(True) => "TRUE"
    Some(False) => "FALSE"
    Some(Null) => ""
    Some(Number(n, ..)) => {
      guard !n.is_nan() && !n.is_inf() else {
        @failure.reject(
          "invalid-operation",
          "Non-finite numeric cell value",
          part="\{part}.value",
        )
      }
      if n == 0.0 {
        "0"
      } else if n.floor() == n && n.abs() <= 9007199254740991.0 {
        n.to_int64().to_string()
      } else {
        n.to_string()
      }
    }
    _ =>
      @failure.reject(
        "invalid-operation",
        "Expected cell 'value' field",
        part="\{part}.value",
      )
  }
}

///|
fn xlsx_batch_border_opt(
  obj : Map[String, Json],
  key : String,
  part : String,
) -> CellBorder? raise @failure.Failure {
  match obj.get(key) {
    None | Some(Null) => None
    Some(value) => {
      let border : CellBorder = @json.from_json(value) catch {
        err =>
          @failure.reject(
            "invalid-operation",
            "Invalid border '\{key}': \{err}",
            part="\{part}.\{key}",
          )
      }
      Some(border)
    }
  }
}

///|
fn xlsx_batch_resolve_sheet(
  candidate : Session,
  obj : Map[String, Json],
  part : String,
) -> String raise @failure.Failure {
  let id = xlsx_batch_opt_string(obj, "sheet", part).unwrap_or(
    candidate.selection.0,
  )
  ignore(candidate.sheet_index(id))
  id
}

///|
fn xlsx_batch_select_target(
  candidate : Session,
  sheet_id : String,
  obj : Map[String, Json],
  part : String,
) -> Unit raise @failure.Failure {
  let range_str = match xlsx_batch_opt_string(obj, "range", part) {
    Some(r) => r
    None =>
      if candidate.selection.0 == sheet_id {
        candidate.selection.1.name()
      } else {
        "A1"
      }
  }
  ignore(Range::parse(range_str))
  ignore(candidate.select(candidate.revision, sheet_id, range_str))
}

///|
fn xlsx_batch_apply_step(
  candidate : Session,
  op : String,
  obj : Map[String, Json],
  part : String,
) -> Unit raise @failure.Failure {
  let sheet_id = xlsx_batch_resolve_sheet(candidate, obj, part)
  let rev = candidate.revision
  match op {
    "setXlsxCell" => {
      let addr = Address::parse(xlsx_batch_req_string(obj, "address", part)).name()
      let value = xlsx_batch_cell_text(obj, part)
      let literal = xlsx_batch_opt_bool(obj, "literal", false, part)
      ignore(candidate.replace(rev, sheet_id, addr, [[value]], literal~))
    }
    "clearXlsxCells" => {
      xlsx_batch_select_target(candidate, sheet_id, obj, part)
      let mode = xlsx_batch_opt_string(obj, "mode", part).unwrap_or("contents")
      ignore(candidate.clear(candidate.revision, mode~))
    }
    "formatXlsxCells" => {
      guard obj.get("patch") is Some(patch_json) else {
        @failure.reject(
          "invalid-operation",
          "Expected 'patch' object for formatXlsxCells",
          part="\{part}.patch",
        )
      }
      let patch : CellFormat = @json.from_json(patch_json) catch {
        err =>
          @failure.reject(
            "invalid-operation",
            "Invalid cell format patch: \{err}",
            part="\{part}.patch",
          )
      }
      xlsx_batch_select_target(candidate, sheet_id, obj, part)
      ignore(candidate.format_cells(candidate.revision, patch))
    }
    "setXlsxNumberFormat" => {
      let format = xlsx_batch_req_string(obj, "format", part)
      xlsx_batch_select_target(candidate, sheet_id, obj, part)
      ignore(
        candidate.format_cells(
          candidate.revision,
          CellFormat::new(numberFormat=Some(format)),
        ),
      )
    }
    "setXlsxBorders" => {
      let all = xlsx_batch_border_opt(obj, "all", part)
      fn pick(key : String) -> CellBorder? raise @failure.Failure {
        match xlsx_batch_border_opt(obj, key, part) {
          Some(v) => Some(v)
          None => all
        }
      }
      let left = pick("left")
      let right = pick("right")
      let top = pick("top")
      let bottom = pick("bottom")
      xlsx_batch_select_target(candidate, sheet_id, obj, part)
      ignore(
        candidate.format_cells(
          candidate.revision,
          CellFormat::new(left~, right~, top~, bottom~),
        ),
      )
    }
    "mergeXlsxCells" => {
      let range = xlsx_batch_req_string(obj, "range", part)
      ignore(Range::parse(range))
      let discard = xlsx_batch_opt_bool(obj, "discard", false, part)
      ignore(candidate.edit_sheet(rev, sheet_id, Merge(range, discard)))
    }
    "unmergeXlsxCells" => {
      let range = xlsx_batch_req_string(obj, "range", part)
      ignore(Range::parse(range))
      ignore(candidate.edit_sheet(rev, sheet_id, Unmerge(range)))
    }
    "setXlsxRowHeight" => {
      let first = xlsx_batch_req_int(obj, "first", part)
      let last = xlsx_batch_opt_int(obj, "last", first, part)
      let height = xlsx_batch_req_double(obj, "height", part)
      ignore(
        candidate.edit_sheet(rev, sheet_id, RowHeight(first, last, height)),
      )
    }
    "setXlsxColumnWidth" => {
      let first = xlsx_batch_req_int(obj, "first", part)
      let last = xlsx_batch_opt_int(obj, "last", first, part)
      let width = xlsx_batch_req_double(obj, "width", part)
      ignore(
        candidate.edit_sheet(rev, sheet_id, ColumnWidth(first, last, width)),
      )
    }
    "insertXlsxRows" => {
      let first = xlsx_batch_req_int(obj, "first", part)
      let count = xlsx_batch_req_int(obj, "count", part)
      ignore(candidate.edit_sheet(rev, sheet_id, InsertRows(first, count)))
    }
    "deleteXlsxRows" => {
      let first = xlsx_batch_req_int(obj, "first", part)
      let count = xlsx_batch_req_int(obj, "count", part)
      ignore(candidate.edit_sheet(rev, sheet_id, DeleteRows(first, count)))
    }
    "insertXlsxColumns" => {
      let first = xlsx_batch_req_int(obj, "first", part)
      let count = xlsx_batch_req_int(obj, "count", part)
      ignore(candidate.edit_sheet(rev, sheet_id, InsertColumns(first, count)))
    }
    "deleteXlsxColumns" => {
      let first = xlsx_batch_req_int(obj, "first", part)
      let count = xlsx_batch_req_int(obj, "count", part)
      ignore(candidate.edit_sheet(rev, sheet_id, DeleteColumns(first, count)))
    }
    "setXlsxNote" => {
      let cell = xlsx_batch_req_string(obj, "cell", part)
      ignore(Address::parse(cell))
      let text = xlsx_batch_opt_string(obj, "text", part)
      let author = xlsx_batch_opt_string(obj, "author", part).unwrap_or(
        "Author",
      )
      ignore(candidate.edit_sheet(rev, sheet_id, Note(cell, text, author)))
    }
    "setXlsxHyperlink" => {
      let range = xlsx_batch_req_string(obj, "range", part)
      ignore(Range::parse(range))
      let target = xlsx_batch_opt_string(obj, "target", part)
      ignore(candidate.edit_sheet(rev, sheet_id, Hyperlink(range, target)))
    }
    "setXlsxValidation" => {
      let range = xlsx_batch_req_string(obj, "range", part)
      ignore(Range::parse(range))
      let settings : DataValidation? = match obj.get("settings") {
        None | Some(Null) => None
        Some(value) => {
          let parsed : DataValidation = @json.from_json(value) catch {
            err =>
              @failure.reject(
                "invalid-operation",
                "Invalid data validation settings: \{err}",
                part="\{part}.settings",
              )
          }
          Some(parsed)
        }
      }
      ignore(candidate.edit_sheet(rev, sheet_id, Validation(range, settings)))
    }
    _ =>
      @failure.reject(
        "disallowed-operation",
        "Operation '\{op}' is not allowed inside execute_batch",
        part="\{part}.operation",
      )
  }
}
