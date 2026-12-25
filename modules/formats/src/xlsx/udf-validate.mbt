///|
fn udf_has_control_char(text : String) -> Bool {
  text
  .iter()
  .any(ch => {
    let code = ch.to_int()
    code < 0x20 || code == 0x7f
  })
}

///|
fn udf_is_ident_start(ch : Char) -> Bool {
  (ch >= 'A' && ch <= 'Z') || (ch >= 'a' && ch <= 'z') || ch == '_'
}

///|
fn udf_is_ident_cont(ch : Char) -> Bool {
  udf_is_ident_start(ch) || (ch >= '0' && ch <= '9')
}

///|
fn udf_valid_dotted_identifier(text : String, allow_dots : Bool) -> Bool {
  guard !text.is_empty() && text.length() <= UdfMaxIdentifierUnits else {
    return false
  }
  let mut segment_start = true
  let mut last_dot = false
  for ch in text.iter() {
    if ch == '.' {
      if !allow_dots || segment_start {
        return false
      }
      segment_start = true
      last_dot = true
      continue
    }
    last_dot = false
    if segment_start {
      if !udf_is_ident_start(ch) {
        return false
      }
      segment_start = false
    } else if !udf_is_ident_cont(ch) {
      return false
    }
  }
  !last_dot
}

///|
fn udf_valid_identifier(name : String) -> Bool {
  guard udf_valid_dotted_identifier(name, true) else { return false }
  let upper = name.to_upper()
  if upper is ("R" | "C" | "TRUE" | "FALSE") ||
    upper.has_prefix("_XLFN.") ||
    upper.has_prefix("_XLPM.") {
    return false
  }
  // Reject A1 cell addresses like A1 or XFD1048576.
  let is_addr = (Some(formula_address(upper)) catch { _ => None }) is Some(_)
  !is_addr
}

///|
fn udf_valid_namespace(ns : String) -> Bool {
  udf_valid_dotted_identifier(ns, true)
}

///|
fn udf_valid_error(code : String) -> Bool {
  [
    "#REF!", "#DIV/0!", "#VALUE!", "#N/A", "#NAME?", "#NUM!", "#NULL!", "#SPILL!",
    "#CALC!",
  ].contains(code)
}

///|
fn udf_validate_value(value : Value) -> Unit raise @failure.Failure {
  match value {
    Blank | Boolean(_) => ()
    Number(num) => {
      guard !num.is_nan() && !num.is_inf() else {
        @failure.reject("invalid-operation", "UDF numeric value must be finite")
      }
    }
    Text(text) => {
      guard text.length() <= CellTextUnits && @xml.valid_text(text) else {
        @failure.reject(
          "limit-exceeded", "UDF text value is invalid or exceeds cell limit",
        )
      }
    }
    Error(code) => {
      guard udf_valid_error(code) else {
        @failure.reject(
          "invalid-operation",
          "UDF error code is unsupported: " + code,
        )
      }
    }
  }
}

///|
fn udf_validate_result(
  result : UdfResultValue,
  budgets : UdfBudgets,
  return_kind? : UdfReturnKind,
) -> (Int32, Int64) raise @failure.Failure {
  match result {
    ScalarResult(value) => {
      udf_validate_value(value)
      if return_kind is Some(MatrixReturn) && !(value is Error(_)) {
        @failure.reject(
          "invalid-operation", "UDF declared matrix returnKind; expected matrix result",
        )
      }
      (1, udf_value_bytes(value))
    }
    MatrixResult(rows) => {
      guard !rows.is_empty() && !rows[0].is_empty() else {
        @failure.reject(
          "invalid-operation", "UDF matrix result must be non-empty",
        )
      }
      let height = rows.length()
      let width = rows[0].length()
      guard height <= WorksheetRows && width <= WorksheetColumns else {
        @failure.reject(
          "limit-exceeded", "UDF matrix dimensions exceed worksheet bounds",
        )
      }
      let total = height.to_int64() * width.to_int64()
      guard total <= budgets.maxResultMatrixCells.to_int64() else {
        @failure.reject(
          "limit-exceeded", "UDF result matrix exceeds maxResultMatrixCells budget",
        )
      }
      if return_kind is Some(ScalarReturn) && total > 1L {
        @failure.reject(
          "invalid-operation", "UDF declared scalar returnKind; received multi-cell matrix",
        )
      }
      let mut bytes = 16L
      for row in rows {
        guard row.length() == width else {
          @failure.reject(
            "invalid-operation", "UDF matrix result rows must all have equal length",
          )
        }
        for cell in row {
          udf_validate_value(cell)
          bytes += udf_value_bytes(cell)
          guard bytes <= budgets.maxPendingBytes.to_int64() else {
            @failure.reject(
              "limit-exceeded", "UDF result exceeds maxPendingBytes budget",
            )
          }
        }
      }
      (total.to_int(), bytes)
    }
  }
}

///|
fn is_builtin_excel_function(raw_name : String) -> Bool {
  let name = udf_lookup_key(raw_name)
  if [
      "SUM", "AVERAGE", "MIN", "MAX", "COUNT", "IF", "AND", "OR", "XOR", "NOT", "IFERROR",
      "IFNA", "ISBLANK", "ISNUMBER", "ISTEXT", "ABS", "INT", "MOD", "ROUND", "ROUNDUP",
      "ROUNDDOWN", "LEN", "LEFT", "RIGHT", "MID", "TRIM", "UPPER", "LOWER", "CONCAT",
      "CONCATENATE", "TEXTJOIN", "FIND", "SEARCH", "SUBSTITUTE", "EXACT", "REPT",
      "TEXT", "DATE", "YEAR", "MONTH", "DAY", "TIME", "HOUR", "MINUTE", "SECOND",
      "DAYS", "WEEKDAY", "WEEKNUM", "ISOWEEKNUM", "COUNTA", "COUNTBLANK", "COUNTIF",
      "COUNTIFS", "SUMIF", "SUMIFS", "AVERAGEIF", "AVERAGEIFS", "MINIFS", "MAXIFS",
      "INDEX", "MATCH", "VLOOKUP", "HLOOKUP", "XLOOKUP", "ROW", "COLUMN", "ROWS",
      "COLUMNS", "SUBTOTAL", "SQRT", "POWER", "PRODUCT", "MEDIAN", "SUMSQ", "DEVSQ",
      "VAR", "VAR.S", "PI", "SIN", "COS", "TAN", "RADIANS", "DEGREES", "VARP", "VAR.P",
      "STDEV", "STDEV.S", "STDEVP", "STDEV.P", "MODE", "MODE.SNGL", "LARGE", "SMALL",
      "SUMPRODUCT", "HYPERLINK", "ACOS", "ASIN", "ATAN", "ATAN2", "EXP", "LN", "LOG",
      "LOG10", "SINH", "COSH", "TANH", "ACOSH", "ASINH", "ATANH", "SIGN", "CEILING.MATH",
      "FLOOR.MATH", "CEILING.PRECISE", "FLOOR.PRECISE", "CEILING", "FLOOR", "TRUNC",
      "GCD", "LCM", "FACT", "FACTDOUBLE", "COMBIN", "COMBINA", "MROUND", "QUOTIENT",
      "MULTINOMIAL", "SERIESSUM", "SUMX2MY2", "SUMX2PY2", "SUMXMY2", "MDETERM", "RAND",
      "TODAY", "NOW", "FILTER", "SORT", "SORTBY", "UNIQUE", "SEQUENCE", "LET", "LAMBDA",
      "ISOMITTED", "MAP", "REDUCE", "SCAN", "MAKEARRAY", "BYROW", "BYCOL", "TRUE",
      "FALSE", "SINGLE", "ANCHORARRAY", "ORG.OPENOFFICE.ERRORTYPE",
    ].contains(name) {
    return true
  }
  formula_signatures.any(sig => sig.name == name) ||
  information_formula(name) ||
  numeric_formula(name) ||
  extended_text_arity(name) is Some(_) ||
  array_shape_arity(name) is Some(_) ||
  extended_date_arity(name) is Some(_) ||
  financial_arity(name) is Some(_) ||
  text_delimiter_arity(name) is Some(_) ||
  extended_statistics_arity(name) is Some(_) ||
  random_array_arity(name) is Some(_) ||
  extended_lookup_arity(name) is Some(_) ||
  isolated_math_function(name)
}

///|
fn udf_validate_spec(spec : UdfFunctionSpec) -> Unit raise @failure.Failure {
  guard spec.format == "xlsx" else {
    @failure.reject(
      "invalid-operation",
      "Unsupported UDF format: " + spec.format,
    )
  }
  guard spec.hasImplementation else {
    @failure.reject(
      "invalid-operation",
      "UDF missing implementation: " + spec.ns + "." + spec.name,
    )
  }
  guard udf_valid_namespace(spec.ns) else {
    @failure.reject("invalid-operation", "Invalid UDF namespace: " + spec.ns)
  }
  guard udf_valid_identifier(spec.name) else {
    @failure.reject("invalid-operation", "Invalid UDF name: " + spec.name)
  }
  guard !spec.version.is_empty() &&
    spec.version.length() <= UdfMaxVersionUnits &&
    !udf_has_control_char(spec.version) else {
    @failure.reject("invalid-operation", "Invalid UDF version: " + spec.version)
  }
  guard spec.description.length() <= UdfMaxDescriptionUnits &&
    !udf_has_control_char(spec.description) else {
    @failure.reject(
      "limit-exceeded", "UDF description exceeds limit or contains control characters",
    )
  }
  guard spec.minArgs >= 0 && spec.maxArgs >= spec.minArgs && spec.maxArgs <= 255 else {
    @failure.reject(
      "invalid-operation",
      "Invalid UDF argument bounds for " + spec.qualified_name(),
    )
  }
  if spec.variadic {
    guard spec.maxArgs >= 1 else {
      @failure.reject(
        "invalid-operation",
        "Variadic UDF must allow at least one argument: " +
        spec.qualified_name(),
      )
    }
  }
  guard spec.params.length() <= UdfMaxParams else {
    @failure.reject("limit-exceeded", "UDF param metadata exceeds budget")
  }
  let seen_params : Set[String] = Set([])
  let mut required_params = 0
  let mut seen_optional = false
  for param in spec.params {
    guard udf_valid_dotted_identifier(param.name, false) else {
      @failure.reject(
        "invalid-operation",
        "Invalid UDF parameter name: " + param.name,
      )
    }
    guard param.description.length() <= UdfMaxDescriptionUnits &&
      !udf_has_control_char(param.description) else {
      @failure.reject(
        "limit-exceeded", "UDF parameter description exceeds budget",
      )
    }
    let key = param.name.to_upper()
    guard !seen_params.contains(key) else {
      @failure.reject(
        "invalid-operation",
        "Duplicate UDF parameter name: " + param.name,
      )
    }
    seen_params.insert(key)
    if param.optional {
      seen_optional = true
    } else {
      guard !seen_optional else {
        @failure.reject(
          "invalid-operation",
          "Required UDF parameter cannot follow optional parameter: " +
          param.name,
        )
      }
      required_params += 1
    }
    if param.acceptRange && !spec.acceptRanges {
      @failure.reject(
        "invalid-operation",
        "Parameter acceptRange requires function acceptRanges: " + param.name,
      )
    }
  }
  if !spec.params.is_empty() {
    guard required_params <= spec.minArgs &&
      (spec.variadic || spec.params.length() <= spec.maxArgs) &&
      spec.params.length() >= required_params else {
      @failure.reject(
        "invalid-operation",
        "UDF params do not match minArgs/maxArgs for " + spec.qualified_name(),
      )
    }
  }
  guard !is_builtin_excel_function(spec.name) &&
    !is_builtin_excel_function(spec.qualified_name()) else {
    @failure.reject(
      "invalid-operation",
      "UDF collides with built-in Excel function: " + spec.name,
    )
  }
}
