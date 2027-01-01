///|
/// Derived dependency scanner for charts, pivot caches, and unloaded worksheet formulas.

///|
fn is_formula_tag_delim(code : Int32) -> Bool {
  code == 0x3e || // '>'
  code == 0x20 || // ' '
  code == 0x2f || // '/'
  code == 0x09 || // '\t'
  code == 0x0d || // '\r'
  code == 0x0a // '\n'
}

///|
fn is_formula_tag_start(code : Int32) -> Bool {
  code == 0x3c || code == 0x3a // '<' or ':'
}

///|
/// Fast zero-DOM byte check for `<f` or `:f` followed by an XML tag delimiter.
/// Supports UTF-8/ASCII/single-byte encodings as well as UTF-16LE and UTF-16BE.
fn bytes_may_contain_formula_tag(raw : Bytes) -> Bool {
  let len = raw.length()
  if len < 3 {
    return false
  }
  let is_u16le = (len >= 2 && raw[0] == 0xff && raw[1] == 0xfe) ||
    (len >= 4 && raw[1] == 0x00 && raw[3] == 0x00)
  let is_u16be = !is_u16le &&
    (
      (len >= 2 && raw[0] == 0xfe && raw[1] == 0xff) ||
      (len >= 4 && raw[0] == 0x00 && raw[2] == 0x00)
    )
  if is_u16le || is_u16be {
    let start = if len >= 2 &&
      ((raw[0] == 0xff && raw[1] == 0xfe) || (raw[0] == 0xfe && raw[1] == 0xff)) {
      2
    } else {
      0
    }
    let step = 2
    let mut i = start
    while i + 5 < len {
      let c0 = if is_u16le {
        raw[i].to_int() | (raw[i + 1].to_int() << 8)
      } else {
        (raw[i].to_int() << 8) | raw[i + 1].to_int()
      }
      if is_formula_tag_start(c0) {
        let c1 = if is_u16le {
          raw[i + 2].to_int() | (raw[i + 3].to_int() << 8)
        } else {
          (raw[i + 2].to_int() << 8) | raw[i + 3].to_int()
        }
        let c2 = if is_u16le {
          raw[i + 4].to_int() | (raw[i + 5].to_int() << 8)
        } else {
          (raw[i + 4].to_int() << 8) | raw[i + 5].to_int()
        }
        if c1 == 0x66 && is_formula_tag_delim(c2) {
          return true
        }
      }
      i += step
    }
    return false
  }
  let mut i = 0
  while i + 2 < len {
    let b0 = raw[i].to_int()
    if is_formula_tag_start(b0) &&
      raw[i + 1] == 0x66 &&
      is_formula_tag_delim(raw[i + 2].to_int()) {
      return true
    }
    i += 1
  }
  false
}

///|
fn is_chart_part(opc : @opc.OpcPackage, part : String) -> Bool {
  match opc.content_type(part) {
    Some(ct) => {
      let lower_ct = ct.to_lower()
      if lower_ct.contains("chartstyle") || lower_ct.contains("chartcolorstyle") {
        return false
      }
      if lower_ct.contains("drawingml.chart") && lower_ct.contains("+xml") {
        return true
      }
    }
    None => ()
  }
  let lower = part.to_lower()
  lower.has_prefix("xl/charts/") &&
  lower.has_suffix(".xml") &&
  !lower.contains("/_rels/")
}

///|
fn is_pivot_cache_def_part(opc : @opc.OpcPackage, part : String) -> Bool {
  match opc.content_type(part) {
    Some(ct) =>
      if ct.to_lower().contains("pivotcachedefinition+xml") {
        return true
      }
    None => ()
  }
  let lower = part.to_lower()
  lower.has_prefix("xl/pivotcache/pivotcachedefinition") &&
  lower.has_suffix(".xml") &&
  !lower.contains("/_rels/")
}

///|
fn has_unqualified_ref(refs : ReadOnlyArray[@store.FormulaRef]) -> Bool {
  for r in refs {
    let sheet_opt = match r {
      Cell(sheet~, ..) => sheet
      Range(sheet~, ..) => sheet
      Cols(sheet~, ..) => sheet
      Rows(sheet~, ..) => sheet
    }
    if sheet_opt is None {
      return true
    }
  }
  false
}

///|
fn quote_sheet_prefix(sheet_name : String) -> String {
  let out = StringBuilder()
  out.write_char('\'')
  for ch in sheet_name {
    if ch == '\'' {
      out.write_string("''")
    } else {
      out.write_char(ch)
    }
  }
  out.write_string("'!")
  out.to_string()
}

///|
fn scan_chart_part(
  opc : @opc.OpcPackage,
  part : String,
  supported : Array[String],
  out : Array[@store.DerivedDependency],
) -> Unit raise @base.CoreError {
  let doc = opc.read_xml(part)
  @xml.check_document_must_understand(doc, supported)
  for node in doc.nodes() {
    let canonical_ns = node.canonical_namespace_uri()
    if canonical_ns == CHART_NS && node.local_name == "externalData" {
      out.push(
        @store.DerivedDependency::new(
          kind=@store.DerivedDepKind::ExternalOrOpaqueDerived(
            part~,
            detail="externalData",
          ),
          source_sheet="",
          refs=ReadOnlyArray::from_array([]),
          conservative_unresolved=true,
        ),
      )
      continue
    }
    let is_chart_formula = (canonical_ns == CHART_NS && node.local_name == "f") ||
      (node.local_name == "formula" && canonical_ns.contains("chart"))
    if !is_chart_formula {
      continue
    }
    let expr = node.text.trim().to_owned()
    if expr.is_empty() {
      continue
    }
    let fc = @store.FormulaCell::from_xml(
      expr~,
      raw_f_xml=doc.raw_slice(node.id).to_owned(),
      cached_value=@store.CellValue::Empty,
    )
    let unresolved = fc.conservative_volatile_or_unresolved ||
      fc.refs.is_empty() ||
      has_unqualified_ref(fc.refs)
    out.push(
      @store.DerivedDependency::new(
        kind=@store.DerivedDepKind::Chart(part~, formula=expr),
        source_sheet="",
        refs=fc.refs,
        conservative_unresolved=unresolved,
      ),
    )
  }
}

///|
fn scan_pivot_cache_part(
  opc : @opc.OpcPackage,
  part : String,
  supported : Array[String],
  out : Array[@store.DerivedDependency],
) -> Unit raise @base.CoreError {
  let doc = opc.read_xml(part)
  @xml.check_document_must_understand(doc, supported)
  let mut found_worksheet_source = false
  let mut has_non_worksheet_cache_source = false
  for node in doc.nodes() {
    if node.canonical_namespace_uri() != SPREADSHEETML_NS {
      continue
    }
    if node.local_name == "cacheSource" {
      if node.attribute("type") is Some(t) && t != "worksheet" {
        has_non_worksheet_cache_source = true
      }
      continue
    }
    if node.local_name != "worksheetSource" {
      continue
    }
    found_worksheet_source = true
    match (node.attribute("sheet"), node.attribute("ref")) {
      (Some(sheet_name), Some(ref_str)) => {
        let trimmed_ref = ref_str.trim().to_owned()
        let qualified = quote_sheet_prefix(sheet_name) + trimmed_ref
        let fc = @store.FormulaCell::from_xml(
          expr=qualified,
          raw_f_xml=doc.raw_slice(node.id).to_owned(),
          cached_value=@store.CellValue::Empty,
        )
        let unresolved = fc.conservative_volatile_or_unresolved ||
          fc.refs.is_empty() ||
          has_unqualified_ref(fc.refs)
        out.push(
          @store.DerivedDependency::new(
            kind=@store.DerivedDepKind::ExternalOrOpaqueDerived(
              part~,
              detail="worksheetSource \{sheet_name}!\{trimmed_ref}",
            ),
            source_sheet=sheet_name,
            refs=fc.refs,
            conservative_unresolved=unresolved,
          ),
        )
      }
      _ => {
        let detail = match node.attribute("name") {
          Some(n) => "worksheetSource name=\{n}"
          None => "worksheetSource opaque"
        }
        out.push(
          @store.DerivedDependency::new(
            kind=@store.DerivedDepKind::ExternalOrOpaqueDerived(part~, detail~),
            source_sheet="",
            refs=ReadOnlyArray::from_array([]),
            conservative_unresolved=true,
          ),
        )
      }
    }
  }
  if has_non_worksheet_cache_source || !found_worksheet_source {
    out.push(
      @store.DerivedDependency::new(
        kind=@store.DerivedDepKind::ExternalOrOpaqueDerived(
          part~,
          detail="pivotCache",
        ),
        source_sheet="",
        refs=ReadOnlyArray::from_array([]),
        conservative_unresolved=true,
      ),
    )
  }
}

///|
fn scan_unloaded_sheet_formulas(
  opc : @opc.OpcPackage,
  sheet : @store.SheetState,
  supported : Array[String],
  out : Array[@store.DerivedDependency],
) -> Unit raise @base.CoreError {
  let raw = opc.read_part(sheet.part_path)
  if !bytes_may_contain_formula_tag(raw) {
    return
  }
  let doc = @xml.XmlDocument::parse_bytes(raw)
  @xml.check_document_must_understand(doc, supported)
  let root = doc.root()
  guard root.local_name == "worksheet" &&
    root.canonical_namespace_uri() == SPREADSHEETML_NS else {
    return
  }
  guard find_effective_child(doc, root.id, "sheetData", supported)
    is Some(sd_id) else {
    return
  }
  let shared_masters : Map[String, (@store.CellCoord, String)] = Map([])
  let pending_slaves : Array[(@store.CellCoord, String?, String)] = []
  let mut next_row = 1
  for rid in @xml.effective_children(doc, sd_id, supported) {
    let row_node = doc.node(rid).unwrap()
    if row_node.local_name != "row" ||
      row_node.canonical_namespace_uri() != SPREADSHEETML_NS {
      continue
    }
    let row_num = match row_node.attribute("r") {
      Some(r_raw) => parse_non_negative_int(r_raw, "row.r")
      None => next_row
    }
    next_row = row_num + 1
    let mut next_col = 1
    for cid in @xml.effective_children(doc, rid, supported) {
      let c_node = doc.node(cid).unwrap()
      if c_node.local_name != "c" ||
        c_node.canonical_namespace_uri() != SPREADSHEETML_NS {
        continue
      }
      let coord = match c_node.attribute("r") {
        Some(a1) => @store.CellCoord::parse_a1(a1)
        None => @store.CellCoord::new(row=row_num, col=next_col)
      }
      next_col = coord.col + 1
      guard find_effective_child(doc, cid, "f", supported) is Some(fid) else {
        continue
      }
      let f_node = doc.node(fid).unwrap()
      let f_type = f_node.attribute("t")
      let f_si = f_node.attribute("si")
      let f_expr = f_node.text
      let raw_f_xml = doc.raw_slice(fid).to_owned()
      if f_type == Some("shared") && f_expr.trim().is_empty() {
        pending_slaves.push((coord, f_si, raw_f_xml))
      } else {
        if f_type == Some("shared") && f_si is Some(si) {
          shared_masters[si] = (coord, f_expr)
        }
        let unresolved = f_type == Some("array") || f_type == Some("dataTable")
        let fc = @store.FormulaCell::from_xml(
          expr=f_expr,
          raw_f_xml~,
          cached_value=@store.CellValue::Empty,
          unresolved_override=unresolved,
        )
        out.push(
          @store.DerivedDependency::new(
            kind=@store.DerivedDepKind::Formula(sheet=sheet.name, coord~),
            source_sheet=sheet.name,
            refs=fc.refs,
            conservative_unresolved=fc.conservative_volatile_or_unresolved,
          ),
        )
      }
    }
  }
  for slave in pending_slaves {
    let (coord, f_si, raw_f_xml) = slave
    let fc = match f_si {
      Some(si) =>
        match shared_masters.get(si) {
          Some((master_coord, master_expr)) =>
            @store.FormulaCell::from_shared_master(
              master_expr~,
              master_coord~,
              slave_coord=coord,
              raw_f_xml~,
              cached_value=@store.CellValue::Empty,
            )
          None =>
            @store.FormulaCell::from_xml(
              expr="",
              raw_f_xml~,
              cached_value=@store.CellValue::Empty,
              unresolved_override=true,
            )
        }
      None =>
        @store.FormulaCell::from_xml(
          expr="",
          raw_f_xml~,
          cached_value=@store.CellValue::Empty,
          unresolved_override=true,
        )
    }
    out.push(
      @store.DerivedDependency::new(
        kind=@store.DerivedDepKind::Formula(sheet=sheet.name, coord~),
        source_sheet=sheet.name,
        refs=fc.refs,
        conservative_unresolved=fc.conservative_volatile_or_unresolved,
      ),
    )
  }
}

///|
/// Build (or return cached) `DerivedDependencyIndex` for charts, pivot caches,
/// and unloaded worksheet formulas without materializing `SheetState.cells`.
/// Never called during `open` or read-only `get_cell`.
pub fn XlsxContainer::ensure_derived_deps(
  self : XlsxContainer,
  sheets : ReadOnlyArray[@store.SheetState],
) -> @store.DerivedDependencyIndex raise @base.CoreError {
  if self.derived_deps is Some(cached) {
    return cached
  }
  let supported = supported_ooxml_uris()
  let entries : Array[@store.DerivedDependency] = []
  for part in self.opc.part_names() {
    if is_chart_part(self.opc, part) {
      scan_chart_part(self.opc, part, supported, entries)
    } else if is_pivot_cache_def_part(self.opc, part) {
      scan_pivot_cache_part(self.opc, part, supported, entries)
    }
  }
  for sheet in sheets {
    if !sheet.is_loaded() {
      scan_unloaded_sheet_formulas(self.opc, sheet, supported, entries)
    }
  }
  let index = @store.DerivedDependencyIndex::from_array(entries)
  self.derived_deps = Some(index)
  index
}
