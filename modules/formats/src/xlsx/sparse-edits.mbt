///|
priv enum SparseCellEdit {
  Cleared(style~ : Int32, original_shared~ : Bool)
  Written(value~ : Value, style~ : Int32, original_shared~ : Bool)
}

///|
priv struct SparseHistoryDelta {
  sheet_id : String
  address : Address
  before_edit : SparseCellEdit?
  after_edit : SparseCellEdit?
  before_value : Value
  after_value : Value
  existed_in_raw : Bool
  row_existed_in_raw : Bool
}

///|
priv struct SparseCacheDelta {
  sheet_index : Int32
  sheet_id : String
  address : Address
  before_cache : Value?
  after_cache : Value?
}

///|
priv struct SparseScannedFormula {
  address : Address
  source : String
  is_array : Bool
  is_shared_group : Bool
  has_unknown_markup : Bool
}

///|
priv struct SparseScanState {
  formulas : Array[SparseScannedFormula]
  shared_anchors : Map[Int32, (Address, Range, String)]
  mut formula_bytes : Int32
  mut formula_source_units : Int32
  mut shared_refs : Int32
  mut has_shared_formulas : Bool
  mut has_formula_overflow : Bool
  mut max_row : Int32
  mut max_col : Int32
  mut max_row_tag_bytes : Int32
  mut max_cell_prefix_bytes : Int32
  mut prev_observed_row : Int32
  mut has_unsorted_coords : Bool
  mut scan_error : String
}

///|
fn SparseScanState::new() -> SparseScanState {
  {
    formulas: [],
    shared_anchors: Map([]),
    formula_bytes: 0,
    formula_source_units: 0,
    shared_refs: 0,
    has_shared_formulas: false,
    has_formula_overflow: false,
    max_row: 0,
    max_col: 0,
    max_row_tag_bytes: 3,
    max_cell_prefix_bytes: 0,
    prev_observed_row: 0,
    has_unsorted_coords: false,
    scan_error: "",
  }
}

///|
priv struct SparseRectResult {
  cells : Map[(Int32, Int32), Cell]
  row_styles : Map[Int32, Int32]
  hidden_rows : Set[Int32]
  row_heights : Map[Int32, Double]
  existing_rows : Set[Int32]
  mut work_units : Int32
}

///|
priv struct SparseRectScanState {
  range : Range
  max_cells : Int32
  cache_tag : Int32
  wanted_coords : Set[(Int32, Int32)]?
  collect_row_heights : Bool
  collect_row_meta : Bool
  extra_meta_rows : Set[Int32]?
  revision : Int32
  window_version : Int32
  mut next_idx : Int32
  mut active_stream : @archive.EntryStream?
  mut run_start_offset : Int64
  mut run_end_offset : Int64
  mut run_end_idx : Int32
  mut carry : Bytes
  mut prev_row : Int32
  mut sheet_depth : Int32
  result : SparseRectResult
}

///|
priv struct SparseFormula {
  address : Address
  source : String
  expression : Expression
  dependencies : Array[Dependency]
}

///|
priv struct SparseAudit {
  formulas : Array[SparseFormula]
  cross_sheet_formulas : Array[(Int32, SparseFormula)]
  requires_full_check : Bool
  point_cache : Map[(Int32, Address), Value]
  unsupported_points : Set[(Int32, Address)]
}

///|
fn SparseCellEdit::is_shared_override(self : SparseCellEdit) -> Bool {
  match self {
    Cleared(original_shared~, ..) | Written(original_shared~, ..) =>
      original_shared
  }
}

///|
fn SparseCellEdit::style(self : SparseCellEdit) -> Int32 {
  match self {
    Cleared(style~, ..) | Written(style~, ..) => style
  }
}

///|
fn SparseCellEdit::value(self : SparseCellEdit) -> Value {
  match self {
    Cleared(..) => Blank
    Written(value~, ..) => value
  }
}

///|
fn Sheet::has_sparse_changes(self : Sheet) -> Bool {
  !self.sparse_edits.is_empty() || !self.sparse_cache_edits.is_empty()
}

///|
fn Sheet::sparse_shared_delta(self : Sheet) -> Int32 {
  let mut delta = 0
  for _, edit in self.sparse_edits {
    if edit.is_shared_override() {
      delta -= 1
    }
  }
  delta
}

///|
fn make_sparse_cell(address : Address, edit : SparseCellEdit) -> Cell {
  {
    address,
    node: -1,
    style: edit.style(),
    value: edit.value(),
    formula: None,
    group: None,
    shared: None,
    read_only: "",
    calculation_supported: true,
    dynamic_range: None,
    legacy_array_range: None,
  }
}

///|
fn make_cleared_cell(address : Address, style : Int32) -> Cell {
  {
    address,
    node: -1,
    style,
    value: Blank,
    formula: None,
    group: None,
    shared: None,
    read_only: "",
    calculation_supported: true,
    dynamic_range: None,
    legacy_array_range: None,
  }
}

///|
fn Sheet::effective_cell(
  self : Sheet,
  address : Address,
) -> Cell? raise @failure.Failure {
  let coord = (address.row, address.column)
  match self.sparse_edits.get(coord) {
    Some(Cleared(style~, ..)) => Some(make_cleared_cell(address, style))
    Some(Written(..) as edit) => Some(make_sparse_cell(address, edit))
    None =>
      match self.cells.get(address.name()) {
        Some(cell) =>
          match self.sparse_cache_edits.get(coord) {
            Some(cached) => Some({ ..cell, value: cached, })
            None => Some(cell)
          }
        None => None
      }
  }
}

///|
fn extend_bounds(bounds : Range?, row : Int32, col : Int32) -> Range? {
  Some(
    match bounds {
      None => { top: row, left: col, bottom: row, right: col, }
      Some(b) =>
        {
          top: b.top.min(row),
          left: b.left.min(col),
          bottom: b.bottom.max(row),
          right: b.right.max(col),
        }
    },
  )
}

///|
fn Sheet::sparse_write_list(
  self : Sheet,
) -> (Array[MergedWriteCell], Range?) raise @failure.Failure {
  let edits : Array[MergedWriteCell] = []
  let mut bounds : Range? = None
  let coords : Set[(Int32, Int32)] = Set([])
  for coord, _ in self.sparse_edits {
    coords.insert(coord)
  }
  for coord, _ in self.sparse_cache_edits {
    coords.insert(coord)
  }
  let sorted = coords.to_array()
  sorted.sort()
  for coord in sorted {
    let (row, col) = coord
    let address = Address::{ row, column: col, }.name()
    match self.sparse_edits.get(coord) {
      Some(Cleared(style~, ..)) => {
        let style_opt = if style > 0 { Some(style) } else { None }
        edits.push({
          row,
          column: col,
          address,
          kind: ReplaceValue(Blank, style_opt),
        })
      }
      Some(Written(value~, style~, ..)) => {
        let style_opt = if style > 0 { Some(style) } else { None }
        edits.push({
          row,
          column: col,
          address,
          kind: ReplaceValue(value, style_opt),
        })
        bounds = extend_bounds(bounds, row, col)
      }
      None =>
        if self.sparse_cache_edits.get(coord) is Some(cached) {
          edits.push({
            row,
            column: col,
            address,
            kind: UpdateFormulaCache(cached),
          })
          bounds = extend_bounds(bounds, row, col)
        }
    }
  }
  (edits, bounds)
}

///|
fn Session::is_sparse_sheet(self : Session, part : String) -> Bool {
  self.row_blocks is Some({ part: active, .. }) && active == part
}

///|
fn Session::sparse_range_resident(
  self : Session,
  part : String,
  range : Range,
) -> Bool {
  guard self.row_blocks is Some(blocks) && blocks.part == part else {
    return true
  }
  if !blocks.complete && blocks.max_row < range.bottom {
    return false
  }
  guard blocks.installed_version == blocks.window_version else { return false }
  let (win_min, win_max) = window_row_bounds(blocks, blocks.installed_span)
  if range.top < win_min || range.bottom > win_max {
    return false
  }
  let mut matched = false
  for idx, blk in blocks.blocks {
    if blk.last_row < range.top {
      continue
    }
    if blk.first_row > range.bottom {
      break
    }
    matched = true
    if blk.xml is None {
      return false
    }
    guard blocks.installed_span is Some((span_start, span_stop)) &&
      idx >= span_start &&
      idx <= span_stop else {
      return false
    }
  }
  ignore(matched)
  true
}

///|
fn parse_row_style(
  row_bytes : Bytes,
  open_end : Int32,
  style_count : Int32,
) -> Int32? raise @failure.Failure {
  for (name, val, _) in scan_tag_attributes(row_bytes, 1, open_end) {
    if name == "s" {
      return Some(natural(val, (style_count - 1).max(0)))
    }
  }
  None
}

///|
fn parse_sparse_cell(
  raw_cell : Bytes,
  row_num : Int32,
  col : Int32,
  row_style : Int32?,
  column_styles : Array[(Int32, Int32, Int32)],
  strings : Array[(String, Bool)],
  style_count : Int32,
  sml_prefixes~ : Set[String] = Set([]),
  known_shared~ : Map[Int32, (Address, Range, String)] = Map([]),
) -> Cell raise @failure.Failure {
  let mut style = row_style.unwrap_or(column_style(column_styles, col))
  let mut shared : Int32? = None
  let mut formula : String? = None
  let mut group : Int32? = None
  let mut rich = false
  let mut has_cm = false
  let mut is_array = false
  let mut unsupported_formula = false
  let mut unknown = false
  let mut kind = "n"
  let mut cell_scope = sml_prefixes
  if tag_end(raw_cell, 0) is Some(open_end) {
    let qname = tag_token(raw_cell, 0)
    let cell_prefix = match qname.find(":") {
      Some(i) => qname[:i + 1].to_owned()
      None => ""
    }
    cell_scope = scope_sml_prefixes(
      raw_cell,
      1,
      open_end,
      if sml_prefixes.is_empty() {
        Set([cell_prefix])
      } else {
        sml_prefixes
      },
    )
    let mut is_shared_str = false
    for (name, val, _) in scan_tag_attributes(raw_cell, 1, open_end) {
      if name == "xmlns" || name.has_prefix("xmlns:") {
        continue
      }
      if name.contains(":") {
        unknown = true
        continue
      }
      match name {
        "r" => ()
        "s" => style = natural(val, (style_count - 1).max(0))
        "t" => {
          kind = val
          if val == "s" {
            is_shared_str = true
          }
        }
        "cm" => has_cm = true
        _ => unknown = true
      }
    }
    let self_closing = open_end >= 2 && raw_cell[open_end - 2] == b'/'
    if !self_closing {
      let close_start = closing_tag_start(raw_cell, open_end, qname)
      let children = collect_cell_children(raw_cell, open_end, close_start)
      for (child_qname, local_name, slice) in children {
        if child_qname.has_prefix("#") {
          continue
        }
        if !is_spreadsheet_child(
            child_qname,
            slice,
            cell_prefix,
            sml_prefixes=cell_scope,
          ) ||
          !["f", "v", "is", "extLst"].contains(local_name) {
          unknown = true
          continue
        }
        if local_name == "f" {
          let cb = slice.to_owned()
          if tag_end(cb, 0) is Some(fte) {
            let mut f_type = "normal"
            let mut f_si : String? = None
            for (an, av, _) in scan_tag_attributes(cb, 1, fte) {
              if an == "t" {
                f_type = av
              } else if an == "si" {
                f_si = Some(av)
              }
            }
            if f_type == "array" {
              is_array = true
            } else if f_type == "shared" {
              if f_si is Some(si_val) {
                group = Some(natural(si_val, 2147483647))
              }
            } else if f_type != "normal" {
              unsupported_formula = true
            }
            if !(fte >= 2 && cb[fte - 2] == b'/') {
              let fq = tag_token(cb, 0)
              let fe = closing_tag_start(cb, fte, fq)
              if fe >= fte {
                formula = Some(extract_element_text(cb[fte:fe]))
              }
            } else {
              formula = Some("")
            }
          }
        } else if local_name == "v" && is_shared_str {
          let cb = slice.to_owned()
          if tag_end(cb, 0) is Some(vte) && !(vte >= 2 && cb[vte - 2] == b'/') {
            let vq = tag_token(cb, 0)
            let ve = closing_tag_start(cb, vte, vq)
            if ve > vte {
              let raw_idx = extract_element_text(cb[vte:ve])
              if !raw_idx.is_empty() {
                let idx = natural(raw_idx, (strings.length() - 1).max(0))
                shared = Some(idx)
                if idx < strings.length() && strings[idx].1 {
                  rich = true
                }
              }
            }
          }
        } else if local_name == "is" && kind == "inlineStr" {
          let cb = slice.to_owned()
          let mut pos = 0
          while pos < cb.length() {
            guard find_from(cb, b"<", pos) is Some(lt) else { break }
            guard complete_markup_end(cb, lt) is Some(te) else { break }
            if !starts_with(cb, lt, b"</") &&
              !starts_with(cb, lt, b"<!") &&
              !starts_with(cb, lt, b"<?") {
              let iq = local_xml_name(tag_token(cb, lt))
              if iq == "r" || iq == "rPh" {
                rich = true
              }
            }
            pos = te
          }
        }
      }
    }
  }
  if group is Some(g) && (formula is Some("") || formula is None) {
    match known_shared.get(g) {
      Some((anchor, range, source)) => {
        let addr : Address = { row: row_num, column: col, }
        if range.contains(addr) {
          let shifted : String? = Some(
            shared_formula_source(
              source,
              row_num - anchor.row,
              col - anchor.column,
            ),
          ) catch {
            @failure.Failure(code="limit-exceeded", ..) as err => raise err
            _ => {
              unsupported_formula = true
              None
            }
          }
          if shifted is Some(src) {
            formula = Some(src)
          } else {
            formula = None
          }
        } else {
          unsupported_formula = true
          formula = None
        }
      }
      None => {
        unsupported_formula = true
        formula = None
      }
    }
  }
  let read_only = if rich {
    rich_cell_reason
  } else if has_cm {
    "Dynamic array cell requires full editing"
  } else if is_array {
    "Fixed array formula cell is read-only"
  } else if unsupported_formula {
    "Unsupported formula group"
  } else if unknown || !["n", "b", "e", "s", "inlineStr", "str"].contains(kind) {
    "Unsupported cell editing semantics"
  } else {
    ""
  }
  let value = parse_xml_cell_value(raw_cell, strings, sml_prefixes=cell_scope)
  let calculation_supported = ["n", "b", "e", "s", "inlineStr", "str"].contains(
    kind,
  )
  {
    address: { row: row_num, column: col, },
    node: -1,
    style,
    value,
    formula,
    group,
    shared,
    read_only,
    calculation_supported,
    dynamic_range: None,
    legacy_array_range: None,
  }
}

///|
fn replace_command_fingerprint(
  sheet : String,
  range : String,
  values : Array[Array[String]],
  literal : Bool,
  accept_warnings : Bool,
) -> UInt64 {
  let mut h = 14695981039346656037UL
  let prime = 1099511628211UL
  fn mix_u64(v : UInt64) -> Unit {
    h = (h ^ v) * prime
  }
  fn mix_str(s : String) -> Unit {
    mix_u64(s.length().to_int64().reinterpret_as_uint64())
    for i in 0..<s.length() {
      mix_u64(s.code_unit_at(i).to_int().to_int64().reinterpret_as_uint64())
    }
  }
  mix_str(sheet)
  mix_str(range)
  mix_u64(if literal { 1UL } else { 0UL })
  mix_u64(if accept_warnings { 1UL } else { 0UL })
  mix_u64(values.length().to_int64().reinterpret_as_uint64())
  for row in values {
    mix_u64(row.length().to_int64().reinterpret_as_uint64())
    for cell in row {
      mix_str(cell)
    }
  }
  h
}
