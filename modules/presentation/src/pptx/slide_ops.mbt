///|
/// OPC slide lifecycle preparation (add, duplicate with chart/workbook isolation,
/// and delete with exclusive-part and shared-media refcounting).

///|
/// Prepared payload committed atomically by `PresentationSession::add_slide` or `duplicate_slide`.
pub(all) struct PreparedSlideCreate {
  insert_at : Int32
  new_slot : @model.SlideSlot
  part_overrides : ReadOnlyArray[(String, Bytes)]
  content_types : ReadOnlyArray[(String, String)]
}

///|
/// Prepared payload committed atomically by `PresentationSession::delete_slide`.
pub(all) struct PreparedSlideDelete {
  slide_id : @base.NodeId
  deleted_parts : ReadOnlyArray[String]
  media_external_refs : ReadOnlyArray[(String, Int32)]
}

///|
/// Return sorted `slideLayout` part paths present in the package across all masters.
pub fn PptxContainer::available_layouts(
  self : PptxContainer,
) -> ReadOnlyArray[String] {
  let out : Array[String] = []
  for name in self.opc.part_names() {
    let lower = name.to_lower()
    if lower.has_prefix("ppt/slidelayouts/") && lower.has_suffix(".xml") {
      out.push(name)
    }
  }
  out.sort()
  ReadOnlyArray::from_array(out)
}

///|
/// Return the `slideMaster` part referenced by `layout_part`, if present.
pub fn PptxContainer::master_part_for_layout(
  self : PptxContainer,
  layout_part : String,
) -> String? raise @base.CoreError {
  master_part_for_layout_opc(self.opc, layout_part)
}

///|
fn resolve_insert_index(
  state : @model.PresentationState,
  insert_at : Int32?,
) -> Int32 raise @base.CoreError {
  let len = state.slide_count()
  match insert_at {
    None => len
    Some(idx) => {
      guard idx >= 0 && idx <= len else {
        raise @base.OutOfBounds(index=idx, len~)
      }
      idx
    }
  }
}

///|
fn resolve_default_layout(
  opc : @opc.OpcPackage,
  state : @model.PresentationState,
  requested : String?,
) -> (String?, String?) raise @base.CoreError {
  match requested {
    Some(raw) => {
      let clean = @opc.normalize_part_name(raw)
      guard opc.has_part(raw) else {
        raise @base.InvalidTarget(reason="slide layout not found: \{raw}")
      }
      let actual = match
        opc.part_names().iter().find_first(p => p.to_lower() == clean) {
        Some(p) => p
        None => raw
      }
      (Some(actual), master_part_for_layout_opc(opc, actual))
    }
    None => {
      for slot in state.to_array() {
        if slot.layout_part is Some(lp) && opc.has_part(lp) {
          let mp = match slot.master_part {
            Some(m) => Some(m)
            None => master_part_for_layout_opc(opc, lp)
          }
          return (Some(lp), mp)
        }
      }
      let layouts : Array[String] = []
      for name in opc.part_names() {
        let lower = name.to_lower()
        if lower.has_prefix("ppt/slidelayouts/") && lower.has_suffix(".xml") {
          layouts.push(name)
        }
      }
      layouts.sort()
      if layouts.is_empty() {
        (None, None)
      } else {
        let lp = layouts[0]
        (Some(lp), master_part_for_layout_opc(opc, lp))
      }
    }
  }
}

///|
/// Prepare a clean new slide referencing `layout_part` (or deck default layout).
/// Performs zero mutation of `self` or `state`.
pub fn PptxContainer::prepare_add_slide(
  self : PptxContainer,
  state : @model.PresentationState,
  layout_part~ : String? = None,
  insert_at~ : Int32? = None,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> PreparedSlideCreate raise @base.CoreError {
  cancel.check()
  let idx = resolve_insert_index(state, insert_at)
  let (resolved_layout, resolved_master) = resolve_default_layout(
    self.opc,
    state,
    layout_part,
  )
  let used = collect_used_part_keys(self.opc, state)
  let slide_part = self.allocate_slide_part_path(used)
  let slide_rels_path = @opc.rels_path_for_part(slide_part)
  let slide_id = self.allocate_slide_id(state)
  let rel_id = self.allocate_pres_rel_id(state)
  cancel.check()
  let rel_entries : Array[(String, String, String, Bool)] = []
  let slide_rel_models : Array[@model.SlideRelEntry] = []
  match resolved_layout {
    Some(lp) => {
      let target = relative_target(slide_part, lp)
      rel_entries.push(("rId1", SLIDE_LAYOUT_REL, target, false))
      slide_rel_models.push({
        id: "rId1",
        rel_type: SLIDE_LAYOUT_REL,
        target_part: lp,
        external: false,
      })
    }
    None => ()
  }
  let slide_bytes = build_minimal_slide_xml()
  let rels_bytes = build_rels_xml(rel_entries)
  let data = @model.SlideData::new(
    slide_id~,
    part_path=slide_part,
    shapes=ReadOnlyArray::from_array([]),
    rels=ReadOnlyArray::from_array(slide_rel_models),
    media_targets=ReadOnlyArray::from_array([]),
    non_pic_rel_ids=ReadOnlyArray::from_array([]),
  )
  let new_slot = @model.SlideSlot::new(
    slide_id~,
    part_path=slide_part,
    rel_id~,
    layout_part=resolved_layout,
    master_part=resolved_master,
    loaded=Some(data),
    dirty=false,
  )
  cancel.check()
  {
    insert_at: idx,
    new_slot,
    part_overrides: ReadOnlyArray::from_array([
      (slide_part, slide_bytes),
      (slide_rels_path, rels_bytes),
    ]),
    content_types: ReadOnlyArray::from_array([(slide_part, SLIDE_CONTENT_TYPE)]),
  }
}

///|
fn read_live_slide_xml_bytes(
  container : PptxContainer,
  state : @model.PresentationState,
  slot : @model.SlideSlot,
  data : @model.SlideData,
) -> Bytes raise @base.CoreError {
  if slot.dirty {
    let doc = match state.pending_part_override(slot.part_path) {
      Some(bytes) => @xml.XmlDocument::parse_bytes(bytes)
      None =>
        match container.slide_xml_cache.get(slot.part_path) {
          Some(cached) => cached
          None => container.opc.read_xml(slot.part_path)
        }
    }
    serialize_slide_xml_surgical(doc, data)
  } else {
    match state.pending_part_override(slot.part_path) {
      Some(bytes) => bytes
      None => container.opc.read_part(slot.part_path)
    }
  }
}

///|
fn read_live_part_bytes(
  opc : @opc.OpcPackage,
  state : @model.PresentationState,
  part_path : String,
) -> Bytes raise @base.CoreError {
  match state.pending_part_override(part_path) {
    Some(bytes) => bytes
    None => opc.read_part(part_path)
  }
}

///|
fn lookup_part_content_type(
  opc : @opc.OpcPackage,
  state : @model.PresentationState,
  part_path : String,
  fallback : String,
) -> String {
  match state.pending_part_content_type(part_path) {
    Some(ct) => ct
    None => opc.content_type(part_path).unwrap_or(fallback)
  }
}

///|
/// Deep-clone `source_slide_id` into a fresh slide part, preserving layout/master/theme,
/// keeping media shared, omitting `notesSlide`/`comments` back-refs, and deep-cloning
/// any embedded chart (`chartM.xml`) + workbook (`*.xlsx`) so edits remain strictly isolated.
/// Honors `cancel` between every step with ZERO mutation of `self` or `state`.
pub fn PptxContainer::prepare_duplicate_slide(
  self : PptxContainer,
  state : @model.PresentationState,
  source_slide_id : @base.NodeId,
  insert_at~ : Int32? = None,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> PreparedSlideCreate raise @base.CoreError {
  cancel.check()
  guard state.locate_slide(source_slide_id) is Some(src_index) else {
    raise @base.InvalidTarget(
      reason="slide not found: \{source_slide_id.value()}",
    )
  }
  let target_idx = match insert_at {
    None => src_index + 1
    Some(i) => {
      guard i >= 0 && i <= state.slide_count() else {
        raise @base.OutOfBounds(index=i, len=state.slide_count())
      }
      i
    }
  }
  let src_slot = state.slide_at(src_index).unwrap()
  let src_data = match src_slot.loaded {
    Some(d) => d
    None => self.load_slide(state, src_index).0
  }
  cancel.check()
  let used = collect_used_part_keys(self.opc, state)
  let new_slide_part = self.allocate_slide_part_path(used)
  let new_slide_rels_path = @opc.rels_path_for_part(new_slide_part)
  let new_slide_id = self.allocate_slide_id(state)
  let new_pres_rel_id = self.allocate_pres_rel_id(state)
  let new_slide_bytes = read_live_slide_xml_bytes(
    self, state, src_slot, src_data,
  )
  cancel.check()
  let src_rels_path = @opc.rels_path_for_part(src_slot.part_path)
  let src_rels_raw : Bytes? = match state.pending_part_override(src_rels_path) {
    Some(b) => Some(b)
    None =>
      if self.opc.has_part(src_rels_path) {
        Some(self.opc.read_part(src_rels_path))
      } else {
        None
      }
  }
  let live_rel_ids : Map[String, Bool] = Map([])
  for r in src_data.rels {
    live_rel_ids[r.id] = true
  }
  let orig_rels = match src_rels_raw {
    Some(bytes) => parse_rels_bytes(src_slot.part_path, bytes).0
    None => []
  }
  let overrides : Array[(String, Bytes)] = []
  let content_types : Array[(String, String)] = [
    (
      new_slide_part,
      lookup_part_content_type(
        self.opc,
        state,
        src_slot.part_path,
        SLIDE_CONTENT_TYPE,
      ),
    ),
  ]
  let omit_ids : Map[String, Bool] = Map([])
  let target_rewrites : Map[String, String] = Map([])
  let new_rel_models : Array[@model.SlideRelEntry] = []
  let cloned_chart_map : Map[String, (String, String?)] = Map([])
  let mut resolved_layout = src_slot.layout_part
  let mut resolved_master = src_slot.master_part
  for rel in orig_rels {
    cancel.check()
    if !live_rel_ids.contains(rel.id) {
      omit_ids[rel.id] = true
      continue
    }
    if !rel.external &&
      (
        rel.canonical_kind == NOTES_SLIDE_REL ||
        rel.canonical_kind == COMMENTS_REL
      ) {
      omit_ids[rel.id] = true
      continue
    }
    if !rel.external && rel.canonical_kind == SLIDE_LAYOUT_REL {
      resolved_layout = Some(rel.target)
      resolved_master = master_part_for_layout_opc(self.opc, rel.target)
      let rel_target = relative_target(new_slide_part, rel.target)
      target_rewrites[rel.id] = rel_target
      new_rel_models.push({
        id: rel.id,
        rel_type: rel.canonical_kind,
        target_part: rel.target,
        external: false,
      })
      continue
    }
    if !rel.external &&
      rel.canonical_kind == CHART_REL &&
      (
        self.opc.has_part(rel.target) ||
        state.pending_part_override(rel.target) is Some(_)
      ) {
      let src_chart_part = rel.target
      let src_chart_key = src_chart_part.to_lower()
      let new_chart_part = match cloned_chart_map.get(src_chart_key) {
        Some((cp, _)) => cp
        None => {
          let cp = allocate_unique_part_path(used, "ppt/charts/chart", ".xml")
          let cp_rels_path = @opc.rels_path_for_part(cp)
          let chart_bytes = read_live_part_bytes(
            self.opc,
            state,
            src_chart_part,
          )
          cancel.check()
          overrides.push((cp, chart_bytes))
          content_types.push(
            (
              cp,
              lookup_part_content_type(
                self.opc,
                state,
                src_chart_part,
                CHART_CONTENT_TYPE,
              ),
            ),
          )
          let src_chart_rels_path = @opc.rels_path_for_part(src_chart_part)
          let src_chart_rels_raw : Bytes? = match
            state.pending_part_override(src_chart_rels_path) {
            Some(b) => Some(b)
            None =>
              if self.opc.has_part(src_chart_rels_path) {
                Some(self.opc.read_part(src_chart_rels_path))
              } else {
                None
              }
          }
          let mut cloned_xlsx : String? = None
          if src_chart_rels_raw is Some(crels_bytes) {
            let (crels, _) = parse_rels_bytes(src_chart_part, crels_bytes)
            let c_rewrites : Map[String, String] = Map([])
            for crel in crels {
              cancel.check()
              if crel.external {
                continue
              }
              if is_embedding_rel_info(
                  crel.canonical_kind,
                  crel.target,
                  crel.external,
                ) &&
                (
                  self.opc.has_part(crel.target) ||
                  state.pending_part_override(crel.target) is Some(_)
                ) {
                let ext = part_extension_lower(crel.target)
                let suffix = if ext.is_empty() { ".xlsx" } else { ".\{ext}" }
                let new_emb_part = allocate_unique_part_path(
                  used, "ppt/embeddings/wb", suffix,
                )
                let emb_bytes = read_live_part_bytes(
                  self.opc,
                  state,
                  crel.target,
                )
                cancel.check()
                overrides.push((new_emb_part, emb_bytes))
                content_types.push(
                  (
                    new_emb_part,
                    lookup_part_content_type(
                      self.opc,
                      state,
                      crel.target,
                      XLSX_CONTENT_TYPE,
                    ),
                  ),
                )
                c_rewrites[crel.id] = relative_target(cp, new_emb_part)
                if cloned_xlsx is None {
                  cloned_xlsx = Some(new_emb_part)
                }
              } else {
                c_rewrites[crel.id] = relative_target(cp, crel.target)
              }
            }
            let new_crels_bytes = rewrite_rels_xml_surgical(
              crels_bytes,
              c_rewrites,
              Map([]),
            )
            overrides.push((cp_rels_path, new_crels_bytes))
          }
          cloned_chart_map[src_chart_key] = (cp, cloned_xlsx)
          cp
        }
      }
      target_rewrites[rel.id] = relative_target(new_slide_part, new_chart_part)
      new_rel_models.push({
        id: rel.id,
        rel_type: rel.canonical_kind,
        target_part: new_chart_part,
        external: false,
      })
      continue
    }
    if !rel.external {
      target_rewrites[rel.id] = relative_target(new_slide_part, rel.target)
    }
    new_rel_models.push({
      id: rel.id,
      rel_type: rel.canonical_kind,
      target_part: rel.target,
      external: rel.external,
    })
  }
  cancel.check()
  let new_rels_bytes = match src_rels_raw {
    Some(raw) => rewrite_rels_xml_surgical(raw, target_rewrites, omit_ids)
    None => build_rels_xml([])
  }
  let final_overrides : Array[(String, Bytes)] = [
    (new_slide_part, new_slide_bytes),
    (new_slide_rels_path, new_rels_bytes),
  ]
  for pair in overrides {
    final_overrides.push(pair)
  }
  let new_shapes : Array[@model.ShapeModel] = Array(
    capacity=src_data.shapes.length(),
  )
  for shape in src_data.shapes {
    let next_kind : @model.ShapeKind = match shape.kind {
      @model.Chart(
        rel_id~,
        chart_part~,
        embedded_xlsx_part~,
        external_link~,
        cache~,
      ) =>
        match cloned_chart_map.get(chart_part.to_lower()) {
          Some((new_cp, new_xlsx)) =>
            @model.Chart(
              rel_id~,
              chart_part=new_cp,
              embedded_xlsx_part=match new_xlsx {
                Some(x) => Some(x)
                None => embedded_xlsx_part
              },
              external_link~,
              cache~,
            )
          None => shape.kind
        }
      other => other
    }
    new_shapes.push(shape.clean_copy(kind=next_kind))
  }
  let new_non_pic : Array[String] = []
  for rid in src_data.non_pic_rel_ids {
    if !omit_ids.contains(rid) {
      new_non_pic.push(rid)
    }
  }
  let new_data = @model.SlideData::new(
    slide_id=new_slide_id,
    part_path=new_slide_part,
    shapes=ReadOnlyArray::from_array(new_shapes),
    rels=ReadOnlyArray::from_array(new_rel_models),
    media_targets=src_data.media_targets,
    non_pic_rel_ids=ReadOnlyArray::from_array(new_non_pic),
  )
  let new_slot = @model.SlideSlot::new(
    slide_id=new_slide_id,
    part_path=new_slide_part,
    rel_id=new_pres_rel_id,
    layout_part=resolved_layout,
    master_part=resolved_master,
    loaded=Some(new_data),
    dirty=false,
  )
  cancel.check()
  {
    insert_at: target_idx,
    new_slot,
    part_overrides: ReadOnlyArray::from_array(final_overrides),
    content_types: ReadOnlyArray::from_array(content_types),
  }
}

///|
/// Prepare deletion of `slide_id`, computing exclusively-owned slide/notes/comments/chart/
/// embedding parts and external media reference counts across surviving slides and masters.
pub fn PptxContainer::prepare_delete_slide(
  self : PptxContainer,
  state : @model.PresentationState,
  slide_id : @base.NodeId,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> PreparedSlideDelete raise @base.CoreError {
  cancel.check()
  guard state.slide_count() > 1 else {
    raise @base.InvalidTarget(reason="cannot delete the last remaining slide")
  }
  guard state.locate_slide(slide_id) is Some(target_idx) else {
    raise @base.InvalidTarget(reason="slide not found: \{slide_id.value()}")
  }
  let slot = state.slide_at(target_idx).unwrap()
  let deleted_parts : Array[String] = []
  let deleted_set : Map[String, Bool] = Map([])
  let add_deleted = (p : String) => {
    let k = p.to_lower()
    if !deleted_set.contains(k) {
      deleted_set[k] = true
      deleted_parts.push(p)
    }
  }
  let slide_rels_path = @opc.rels_path_for_part(slot.part_path)
  add_deleted(slide_rels_path)
  let target_rels = match slot.loaded {
    Some(data) => {
      let out : Array[RelInfo] = []
      for r in data.rels {
        out.push({
          id: r.id,
          canonical_kind: r.rel_type,
          target: r.target_part,
          external: r.external,
        })
      }
      out
    }
    None => collect_part_rels(self.opc, state, slot.part_path)
  }
  let other_slide_targets : Map[String, Bool] = Map([])
  let total_slides = state.slide_count()
  for i in 0..<total_slides {
    cancel.check()
    if i == target_idx {
      continue
    }
    let other_slot = state.slide_at(i).unwrap()
    match other_slot.loaded {
      Some(data) =>
        for r in data.rels {
          if !r.external {
            other_slide_targets[r.target_part.to_lower()] = true
          }
        }
      None =>
        for r in collect_part_rels(self.opc, state, other_slot.part_path) {
          if !r.external {
            other_slide_targets[r.target.to_lower()] = true
          }
        }
    }
  }
  let deleted_charts : Array[String] = []
  let deleted_non_slide_owners : Array[String] = []
  let media_candidates : Map[String, String] = Map([])
  for rel in target_rels {
    if rel.external {
      continue
    }
    let tkey = rel.target.to_lower()
    if is_media_rel_info(rel.canonical_kind, rel.target, rel.external) {
      media_candidates[tkey] = rel.target
      continue
    }
    if rel.canonical_kind == CHART_REL {
      if !other_slide_targets.contains(tkey) {
        add_deleted(rel.target)
        add_deleted(@opc.rels_path_for_part(rel.target))
        deleted_charts.push(rel.target)
      }
      continue
    }
    if rel.canonical_kind == NOTES_SLIDE_REL ||
      rel.canonical_kind == COMMENTS_REL {
      if !other_slide_targets.contains(tkey) {
        add_deleted(rel.target)
        add_deleted(@opc.rels_path_for_part(rel.target))
        deleted_non_slide_owners.push(rel.target)
        for nrel in collect_part_rels(self.opc, state, rel.target) {
          if is_media_rel_info(nrel.canonical_kind, nrel.target, nrel.external) {
            media_candidates[nrel.target.to_lower()] = nrel.target
          }
        }
      }
    }
  }
  // Remove exclusively-owned chart embeddings / styles / color styles.
  if !deleted_charts.is_empty() {
    let surviving_chart_targets : Map[String, Bool] = Map([])
    let seen_chart_rels : Map[String, Bool] = Map([])
    for pair in state.pending_part_overrides() {
      let lower = pair.0.to_lower()
      if lower.has_suffix(".rels") &&
        lower.contains("charts/_rels/") &&
        !deleted_set.contains(lower) {
        seen_chart_rels[lower] = true
        if @opc.owner_for_rels_path(pair.0) is Some(owner) && !owner.is_empty() {
          for crel in parse_rels_bytes(owner, pair.1).0 {
            if !crel.external {
              surviving_chart_targets[crel.target.to_lower()] = true
            }
          }
        }
      }
    }
    for name in self.opc.part_names() {
      let lower = name.to_lower()
      if !lower.has_suffix(".rels") ||
        !lower.contains("charts/_rels/") ||
        deleted_set.contains(lower) ||
        state.is_part_deleted(lower) ||
        seen_chart_rels.contains(lower) {
        continue
      }
      if @opc.owner_for_rels_path(name) is Some(owner) && !owner.is_empty() {
        for crel in self.opc.relationships_for(owner) {
          if !crel.external {
            surviving_chart_targets[crel.target.to_lower()] = true
          }
        }
      }
    }
    for chart_part in deleted_charts {
      for crel in collect_part_rels(self.opc, state, chart_part) {
        if is_chart_auxiliary_rel_info(
            crel.canonical_kind,
            crel.target,
            crel.external,
          ) &&
          !surviving_chart_targets.contains(crel.target.to_lower()) {
          add_deleted(crel.target)
        }
      }
    }
  }
  let media_refs : Array[(String, Int32)] = []
  let media_keys : Array[String] = []
  for k, _ in media_candidates {
    media_keys.push(k)
  }
  media_keys.sort()
  let excluding_part = if slot.loaded is None {
    Some(slot.part_path)
  } else {
    None
  }
  for k in media_keys {
    let media_part = media_candidates[k]
    let mut ext = self.external_media_references(
      state,
      media_part,
      excluding_part~,
    )
    // Subtract media refs belonging to non-slide parts deleted right alongside this slide.
    for owner in deleted_non_slide_owners {
      let okey = owner.to_lower()
      if self.non_slide_media_refs_by_part.get(okey) is Some(per_part) {
        ext -= per_part.get(k).unwrap_or(0)
      }
    }
    if ext < 0 {
      ext = 0
    }
    media_refs.push((media_part, ext))
  }
  {
    slide_id,
    deleted_parts: ReadOnlyArray::from_array(deleted_parts),
    media_external_refs: ReadOnlyArray::from_array(media_refs),
  }
}
