///|
/// Lazy embedded-workbook chart editor bridging `wasmoffice/sdk/pptx` and `wasmoffice/sdk/xlsx`.
///
/// Ordinary `wasmoffice/sdk/pptx` stays 100% free of spreadsheet dependencies.
/// Cache reads never instantiate a child `XlsxSession`.
/// Data edits lazily open the embedded workbook, recalculate dependent formulas,
/// surgically patch `ppt/charts/chartN.xml`, save the child `.xlsx`, and commit
/// everything in ONE single outer `PptxSession::commit_embedded_chart_update`.

///|
/// Stateful coordinator tracking lazy embedded-workbook opens for telemetry and verification.
struct PptxEmbeddedChartEditor {
  mut embedded_workbook_opens : Int32
}

///|
/// Create a fresh `PptxEmbeddedChartEditor` with zero opened embedded workbooks.
pub fn PptxEmbeddedChartEditor::new() -> PptxEmbeddedChartEditor {
  { embedded_workbook_opens: 0, }
}

///|
/// Return the number of times a child `XlsxSession` has been opened for chart editing.
pub fn PptxEmbeddedChartEditor::embedded_workbook_opens(
  self : PptxEmbeddedChartEditor,
) -> Int32 {
  self.embedded_workbook_opens
}

///|
priv enum ChartCellEdit {
  Number(Double)
  Text(String)
  Formula(String)
}

///|
fn validate_local_embedded_uri(
  uri : String,
  label~ : String,
) -> Unit raise @base.CoreError {
  let trimmed = uri.trim().to_owned()
  let lower = trimmed.to_lower()
  let deny = fn(reason : String) -> Unit raise @base.CoreError {
    raise @base.PermissionDenied(
      permission=@base.Permission::ManageResources,
      detail="unauthorized \{label} URI '\{uri}': \{reason}",
    )
  }
  if trimmed.is_empty() {
    deny("empty target")
  }
  if lower.contains("://") ||
    lower.has_prefix("http:") ||
    lower.has_prefix("https:") ||
    lower.has_prefix("file:") ||
    lower.has_prefix("ftp:") ||
    lower.has_prefix("data:") {
    deny("external scheme is forbidden")
  }
  if trimmed.has_prefix("/") ||
    trimmed.has_prefix("\\") ||
    trimmed.contains("\\") ||
    trimmed.contains("\u0000") {
    deny("non-local or invalid path character")
  }
  if lower.contains("%2e") || lower.contains("%2f") || lower.contains("%5c") {
    deny("encoded path traversal or separator is forbidden")
  }
  for segment in trimmed.split("/") {
    if segment == "." || segment == ".." {
      deny("relative traversal segment is forbidden")
    }
  }
}

///|
fn resolve_local_chart_target(
  session : @sdk_pptx.PptxSession,
  slide_id : @base.NodeId,
  shape_id : UInt32,
) -> (String, String, @pmodel.ChartCacheData?) raise @base.CoreError {
  // Lazily hydrate slide metadata (never instantiating any workbook) and verify shape is a chart.
  let existing_cache = session.chart_cache(slide_id, shape_id)
  let state = session.state_snapshot().state()
  guard state.slide_by_id(slide_id) is Some(slot) &&
    slot.loaded is Some(slide_data) &&
    slide_data.shape_by_id(shape_id) is Some(shape) else {
    raise @base.InvalidTarget(
      reason="chart shape \{shape_id} not found on slide \{slide_id.value()}",
    )
  }
  guard shape.kind
    is @pmodel.Chart(chart_part~, embedded_xlsx_part~, external_link~, ..) else {
    raise @base.InvalidTarget(
      reason="shape \{shape_id} on slide \{slide_id.value()} is not a chart",
    )
  }
  if external_link {
    raise @base.PermissionDenied(
      permission=@base.Permission::ManageResources,
      detail="external chart workbook link is not authorized",
    )
  }
  validate_local_embedded_uri(chart_part, label="chart part")
  guard embedded_xlsx_part is Some(xlsx_part) else {
    raise @base.InvalidTarget(
      reason="chart shape \{shape_id} on slide \{slide_id.value()} has no embedded workbook",
    )
  }
  validate_local_embedded_uri(xlsx_part, label="embedded workbook part")
  (chart_part, xlsx_part, existing_cache)
}

///|
/// Read cached chart series directly from `ppt/charts/chartN.xml` metadata.
/// NEVER instantiates a child `XlsxSession` (`embedded_workbook_opens` remains unchanged).
pub fn PptxEmbeddedChartEditor::read_cached_series(
  self : PptxEmbeddedChartEditor,
  session : @sdk_pptx.PptxSession,
  slide_id : @base.NodeId,
  shape_id : UInt32,
) -> @pmodel.ChartCacheData raise @base.CoreError {
  ignore(self)
  guard session.chart_cache(slide_id, shape_id) is Some(cache) else {
    raise @base.InvalidTarget(
      reason="chart shape \{shape_id} on slide \{slide_id.value()} has no cached series",
    )
  }
  cache
}

///|
fn PptxEmbeddedChartEditor::edit_chart_cell(
  self : PptxEmbeddedChartEditor,
  session : @sdk_pptx.PptxSession,
  slide_id : @base.NodeId,
  shape_id : UInt32,
  sheet_name : String,
  coord : String,
  edit : ChartCellEdit,
  permissions : @base.PermissionSet,
  budget : @base.Budget?,
  cancel : @base.CancellationToken,
) -> @tx.StateIdentity raise @base.CoreError {
  cancel.check()
  permissions.require(
    @base.Permission::EditContent,
    detail="embedded chart editing requires EditContent permission",
  )
  // Validate coordinate and external-link safety before opening any child workbook.
  ignore(@store.CellCoord::parse_a1(coord))
  if edit is Number(v) && (v.is_nan() || v.is_inf()) {
    raise @base.InvalidTarget(reason="chart cell numeric value must be finite")
  }
  let (expected_chart_part, expected_xlsx_part, primary_cache) = resolve_local_chart_target(
    session, slide_id, shape_id,
  )
  let (primary_chart_part, _) = session.read_chart_bytes(slide_id, shape_id)
  if primary_chart_part != expected_chart_part {
    validate_local_embedded_uri(primary_chart_part, label="chart part")
  }
  let (embedded_xlsx_part, orig_xlsx_bytes) = session.read_embedded_xlsx_bytes(
    slide_id, shape_id,
  )
  if embedded_xlsx_part != expected_xlsx_part {
    validate_local_embedded_uri(
      embedded_xlsx_part,
      label="embedded workbook part",
    )
  }
  // Discover ALL chart parts and owning chart shapes bound to this same embedded workbook.
  let bound_chart_parts = session.chart_parts_for_embedded_xlsx(
    embedded_xlsx_part,
  )
  let part_seen : Map[String, Bool] = Map([])
  let all_chart_parts : Array[String] = []
  let primary_key = primary_chart_part.to_lower()
  part_seen[primary_key] = true
  all_chart_parts.push(primary_chart_part)
  for cp in bound_chart_parts {
    let ck = cp.to_lower()
    if !part_seen.contains(ck) {
      part_seen[ck] = true
      all_chart_parts.push(cp)
    }
  }
  let all_targets = session.find_chart_targets_for_parts(
    ReadOnlyArray::from_array(all_chart_parts),
  )
  let target_list : Array[(@base.NodeId, UInt32, String)] = []
  let target_seen : Map[String, Bool] = Map([])
  for t in all_targets {
    let tk = "\{t.0.value()}:\{t.1}"
    if !target_seen.contains(tk) {
      target_seen[tk] = true
      target_list.push(t)
    }
  }
  let primary_tkey = "\{slide_id.value()}:\{shape_id}"
  if !target_seen.contains(primary_tkey) {
    target_list.push((slide_id, shape_id, primary_chart_part))
  }
  // Parse and validate local formulas for ALL affected chart parts BEFORE opening child xlsx.
  let chart_docs : Array[(String, @xml.XmlDocument, @pmodel.ChartCacheData?)] = []
  let doc_seen : Map[String, Bool] = Map([])
  for t in target_list {
    let (t_slide, t_shape, t_part) = t
    let pk = t_part.to_lower()
    if doc_seen.contains(pk) {
      continue
    }
    doc_seen[pk] = true
    validate_local_embedded_uri(t_part, label="chart part")
    let raw_bytes = session.read_chart_part_bytes(t_part)
    let doc = @xml.XmlDocument::parse_bytes(raw_bytes, budget?, cancel~)
    validate_chart_formulas_local(doc)
    let cache = if t_slide == slide_id && t_shape == shape_id {
      primary_cache
    } else {
      session.chart_cache(t_slide, t_shape)
    }
    chart_docs.push((t_part, doc, cache))
  }
  cancel.check()
  // Lazily open the embedded workbook strictly for this edit operation.
  let xlsx = @sdk_xlsx.XlsxSession::open_bytes(
    orig_xlsx_bytes,
    source_id=embedded_xlsx_part,
    doc_id=session.doc_id(),
    budget?,
    cancel~,
  )
  self.embedded_workbook_opens += 1
  let result : Result[
    (Map[String, (@pmodel.ChartCacheData, Bytes)], Bytes),
    @base.CoreError,
  ] = try {
    xlsx.enable_calculation(mode=@formula.CalcMode::Automatic)
    match edit {
      Number(v) =>
        xlsx.set_cell_number(sheet_name, coord, v, permissions~, cancel~)
      Text(s) =>
        xlsx.set_cell_string(sheet_name, coord, s, permissions~, cancel~)
      Formula(expr) =>
        xlsx.set_cell_formula(sheet_name, coord, expr, permissions~, cancel~)
    }
    cancel.check()
    let patched_map : Map[String, (@pmodel.ChartCacheData, Bytes)] = Map([])
    for entry in chart_docs {
      cancel.check()
      let (t_part, doc, existing_cache) = entry
      patched_map[t_part.to_lower()] = patch_chart_from_workbook(
        doc, existing_cache, xlsx, cancel,
      )
    }
    cancel.check()
    let save_req = xlsx.prepare_save(
      target=@common.SaveTarget::Copy(embedded_xlsx_part),
      cancel~,
    )
    Ok((patched_map, save_req.output_bytes()))
  } catch {
    err => Err(err)
  }
  xlsx.close()
  let (patched_map, updated_xlsx_bytes) = match result {
    Ok(pair) => pair
    Err(err) => raise err
  }
  let updates : Array[@pedit.EmbeddedChartTargetUpdate] = Array(
    capacity=target_list.length(),
  )
  for t in target_list {
    let (t_slide, t_shape, t_part) = t
    let (next_cache, chart_xml_bytes) = patched_map[t_part.to_lower()]
    updates.push(@pedit.EmbeddedChartTargetUpdate::{
      slide_id: t_slide,
      shape_id: t_shape,
      chart_part: t_part,
      next_cache,
      chart_xml_bytes,
    })
  }
  cancel.check()
  ignore(
    session.commit_embedded_chart_updates(
      ReadOnlyArray::from_array(updates),
      embedded_xlsx_part,
      updated_xlsx_bytes,
      permissions~,
      budget?,
      cancel~,
    ),
  )
  session.state_snapshot().state_identity()
}

///|
/// Edit a numeric cell inside a chart's embedded workbook, recalculate dependent formulas,
/// surgically update `ppt/charts/chartN.xml`, and commit chart cache + XML + `.xlsx` in ONE
/// atomic outer `PptxSession` transaction.
pub fn PptxEmbeddedChartEditor::edit_chart_cell_number(
  self : PptxEmbeddedChartEditor,
  session : @sdk_pptx.PptxSession,
  slide_id : @base.NodeId,
  shape_id : UInt32,
  sheet_name~ : String,
  coord~ : String,
  value~ : Double,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @tx.StateIdentity raise @base.CoreError {
  self.edit_chart_cell(
    session,
    slide_id,
    shape_id,
    sheet_name,
    coord,
    Number(value),
    permissions,
    budget,
    cancel,
  )
}

///|
/// Edit a string cell inside a chart's embedded workbook (for example a category label),
/// recalculate dependent formulas, surgically update `ppt/charts/chartN.xml`, and commit
/// atomically inside the outer `PptxSession` transaction.
pub fn PptxEmbeddedChartEditor::edit_chart_cell_string(
  self : PptxEmbeddedChartEditor,
  session : @sdk_pptx.PptxSession,
  slide_id : @base.NodeId,
  shape_id : UInt32,
  sheet_name~ : String,
  coord~ : String,
  value~ : String,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @tx.StateIdentity raise @base.CoreError {
  self.edit_chart_cell(
    session,
    slide_id,
    shape_id,
    sheet_name,
    coord,
    Text(value),
    permissions,
    budget,
    cancel,
  )
}

///|
/// Edit a formula cell inside a chart's embedded workbook, recalculate dependent formulas,
/// surgically update `ppt/charts/chartN.xml`, and commit atomically inside the outer
/// `PptxSession` transaction.
pub fn PptxEmbeddedChartEditor::edit_chart_cell_formula(
  self : PptxEmbeddedChartEditor,
  session : @sdk_pptx.PptxSession,
  slide_id : @base.NodeId,
  shape_id : UInt32,
  sheet_name~ : String,
  coord~ : String,
  expr~ : String,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @tx.StateIdentity raise @base.CoreError {
  self.edit_chart_cell(
    session,
    slide_id,
    shape_id,
    sheet_name,
    coord,
    Formula(expr),
    permissions,
    budget,
    cancel,
  )
}
