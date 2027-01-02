///|
/// Surgical `<mergeCells>` patching, cell formula XML dispatch, and disjoint-union structural region iteration.

///|
fn format_cell_xml_dispatch(
  prefix : String,
  record : @store.CellRecord,
  planned_sst_index : Map[String, Int32],
  formula_states : Map[@store.CellCoord, FormulaSaveState]?,
  raw_f_xml_opt : String?,
  xmlns_attr~ : String = "",
  extra_attrs~ : String = "",
  preserved_children~ : String = "",
) -> String raise @base.CoreError {
  match formula_states {
    Some(fmap) =>
      match fmap.get(record.coord) {
        Some(fstate) =>
          return format_cell_xml_with_formula(
            prefix,
            record,
            fstate,
            raw_f_xml_opt,
            xmlns_attr~,
            extra_attrs~,
            preserved_children~,
          )
        None => ()
      }
    None =>
      if record.formula is Some(fc) {
        let fstate = if record.value is Empty {
          FormulaSaveState::OmitCache(
            formula_expr=Some(fc.expr),
            array_ref=fc.array_ref,
          )
        } else {
          FormulaSaveState::Cached(
            value=record.value,
            formula_expr=Some(fc.expr),
            array_ref=fc.array_ref,
          )
        }
        return format_cell_xml_with_formula(
          prefix,
          record,
          fstate,
          if fc.raw_f_xml.is_empty() {
            None
          } else {
            raw_f_xml_opt
          },
          xmlns_attr~,
          extra_attrs~,
          preserved_children~,
        )
      }
  }
  format_cell_xml(
    prefix,
    record,
    planned_sst_index,
    xmlns_attr~,
    extra_attrs~,
    preserved_children~,
  )
}

///|
fn has_formula_save_state(
  formula_states : Map[@store.CellCoord, FormulaSaveState]?,
  coord : @store.CellCoord,
) -> Bool {
  match formula_states {
    Some(fmap) => fmap.contains(coord)
    None => false
  }
}

///|
fn find_raw_f_xml(
  doc : @xml.XmlDocument,
  cnode : @xml.XmlNode,
  supported : Array[String],
) -> String? raise @base.CoreError {
  match find_effective_child(doc, cnode.id, "f", supported) {
    Some(fid) => Some(doc.raw_slice(fid).to_owned())
    None => None
  }
}

///|
fn is_removed_empty_cell(record : @store.CellRecord) -> Bool {
  record.value is Empty && record.style_index is None
}

///|
fn is_after_merge_cells_element(
  doc : @xml.XmlDocument,
  node_id : Int32,
) -> Bool {
  let node = doc.node(node_id).unwrap()
  if node_contains_extlst(doc, node_id) {
    return true
  }
  if node.canonical_namespace_uri() != SPREADSHEETML_NS {
    return false
  }
  match node.local_name {
    "phoneticPr"
    | "conditionalFormatting"
    | "dataValidations"
    | "hyperlinks"
    | "printOptions"
    | "pageMargins"
    | "pageSetup"
    | "headerFooter"
    | "rowBreaks"
    | "colBreaks"
    | "customProperties"
    | "cellWatches"
    | "ignoredErrors"
    | "smartTags"
    | "drawing"
    | "legacyDrawing"
    | "legacyDrawingHF"
    | "drawingHF"
    | "picture"
    | "oleObjects"
    | "controls"
    | "webPublishItems"
    | "tableParts"
    | "extLst" => true
    _ => false
  }
}

///|
fn filter_non_degenerate_merges(
  merges : ReadOnlyArray[@store.MergeRange],
) -> Array[@store.MergeRange] {
  let out : Array[@store.MergeRange] = []
  for mr in merges {
    if mr.start != mr.end {
      out.push(mr)
    }
  }
  out
}

///|
fn maybe_merge_cells_patch(
  doc : @xml.XmlDocument,
  root : @xml.XmlNode,
  supported : Array[String],
  next_merges : ReadOnlyArray[@store.MergeRange],
  base_merges : ReadOnlyArray[@store.MergeRange],
) -> @xml.XmlPatch? raise @base.CoreError {
  let eff_next = filter_non_degenerate_merges(next_merges)
  let eff_base = filter_non_degenerate_merges(base_merges)
  if eff_next == eff_base {
    return None
  }
  let existing_opt = find_effective_child(doc, root.id, "mergeCells", supported)
  if eff_next.is_empty() {
    match existing_opt {
      Some(mc_id) => {
        let mc_node = doc.node(mc_id).unwrap()
        return Some(
          @xml.XmlPatch::new(
            start=mc_node.raw_start,
            end=mc_node.raw_end,
            replacement="",
          ),
        )
      }
      None => return None
    }
  }
  let (prefix, xmlns_attr) = doc.resolve_tag_context(
    root.id,
    SPREADSHEETML_NS,
    preferred_ns_uri=root.namespace_uri,
  )
  let out = StringBuilder()
  out.write_string(
    "<\{prefix}mergeCells\{xmlns_attr} count=\"\{eff_next.length()}\">",
  )
  for mr in eff_next {
    out.write_string("<\{prefix}mergeCell ref=\"\{mr.to_ref()}\"/>")
  }
  out.write_string("</\{prefix}mergeCells>")
  let frag = out.to_string()
  doc.verify_fragment_semantic(
    root.id,
    frag,
    expected_canonical_ns=SPREADSHEETML_NS,
  )
  match existing_opt {
    Some(mc_id) => {
      let mc_node = doc.node(mc_id).unwrap()
      Some(
        @xml.XmlPatch::new(
          start=mc_node.raw_start,
          end=mc_node.raw_end,
          replacement=frag,
        ),
      )
    }
    None => {
      let mut anchor = root.closing_start
      for cid in root.children {
        if is_after_merge_cells_element(doc, cid) {
          anchor = doc.node(cid).unwrap().raw_start
          break
        }
      }
      Some(@xml.XmlPatch::new(start=anchor, end=anchor, replacement=frag))
    }
  }
}

///|
fn for_each_structural_region(
  grid : @store.SheetGrid,
  min_row_opt : Int32?,
  min_col_opt : Int32?,
  visit : (@store.LiveCell) -> Unit,
) -> Unit {
  match (min_row_opt, min_col_opt) {
    (Some(r), Some(c)) => {
      @store.LiveSpanCursor::for_each_range(
        grid,
        r,
        1,
        @store.MAX_ROW,
        @store.MAX_COL,
        visit,
      )
      if r > 1 {
        @store.LiveSpanCursor::for_each_range(
          grid,
          1,
          c,
          r - 1,
          @store.MAX_COL,
          visit,
        )
      }
    }
    (Some(r), None) =>
      @store.LiveSpanCursor::for_each_range(
        grid,
        r,
        1,
        @store.MAX_ROW,
        @store.MAX_COL,
        visit,
      )
    (None, Some(c)) =>
      @store.LiveSpanCursor::for_each_range(
        grid,
        1,
        c,
        @store.MAX_ROW,
        @store.MAX_COL,
        visit,
      )
    (None, None) =>
      @store.LiveSpanCursor::for_each_range(
        grid,
        1,
        1,
        @store.MAX_ROW,
        @store.MAX_COL,
        visit,
      )
  }
}
