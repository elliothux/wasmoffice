///|
/// Lazy OPC media-reference index and chart/slide discovery helpers for `PptxContainer`.
///
/// Built once on first picture deletion so `K` deletions run in `O(#loaded)` amortized time
/// instead of `O(K * S)`. Covers ALL non-slide `.rels` parts (masters, layouts, notes,
/// diagrams, root `_rels/.rels`, etc.) plus unloaded slide `.rels`.

///|
fn PptxContainer::ensure_media_ref_index(
  self : PptxContainer,
) -> Unit raise @base.CoreError {
  if self.media_ref_index_ready {
    return
  }
  let slide_part_keys : Map[String, Bool] = Map([])
  for rel in self.opc.relationships_for(self.main_part) {
    if !rel.external && rel.canonical_kind == SLIDE_REL {
      slide_part_keys[rel.target.to_lower()] = true
    }
  }
  for part_name in self.opc.part_names() {
    let lower = part_name.to_lower()
    if !lower.has_suffix(".rels") {
      continue
    }
    guard @opc.owner_for_rels_path(part_name) is Some(owner) else { continue }
    let rels = if owner.is_empty() {
      self.opc.root_relationships()
    } else {
      self.opc.relationships_for(owner)
    }
    let owner_key = owner.to_lower()
    let is_slide_owner = slide_part_keys.contains(owner_key)
    for rel in rels {
      if !is_media_or_media_path(rel) {
        continue
      }
      let tkey = rel.target.to_lower()
      if is_slide_owner {
        self.slide_media_ref_totals[tkey] = self.slide_media_ref_totals
          .get(tkey)
          .unwrap_or(0) +
          1
        let per_slide = match self.slide_media_refs_by_part.get(owner_key) {
          Some(m) => m
          None => {
            let m : Map[String, Int32] = Map([])
            self.slide_media_refs_by_part[owner_key] = m
            m
          }
        }
        per_slide[tkey] = per_slide.get(tkey).unwrap_or(0) + 1
      } else {
        self.non_slide_media_refs[tkey] = self.non_slide_media_refs
          .get(tkey)
          .unwrap_or(0) +
          1
        let per_part = match self.non_slide_media_refs_by_part.get(owner_key) {
          Some(m) => m
          None => {
            let m : Map[String, Int32] = Map([])
            self.non_slide_media_refs_by_part[owner_key] = m
            m
          }
        }
        per_part[tkey] = per_part.get(tkey).unwrap_or(0) + 1
      }
    }
  }
  self.media_ref_index_ready = true
}

///|
/// Return external media reference count for `target_part` covering ALL non-slide OPC
/// `.rels` parts (masters, layouts, notes, diagrams, root `_rels/.rels`, etc.) PLUS all
/// currently UNLOADED slides in `state`.
/// Uses a lazily built cached index and iterates only `state.loaded_slide_ids()` (`O(#loaded)`).
pub fn PptxContainer::external_media_references(
  self : PptxContainer,
  state : @model.PresentationState,
  target_part : String,
  excluding_part~ : String? = None,
) -> Int32 raise @base.CoreError {
  self.ensure_media_ref_index()
  let tkey = target_part.to_lower()
  let mut count = self.non_slide_media_refs.get(tkey).unwrap_or(0) +
    self.slide_media_ref_totals.get(tkey).unwrap_or(0)
  for loaded_id in state.loaded_slide_ids() {
    if state.slide_by_id(loaded_id) is Some(slot) {
      let owner_key = slot.part_path.to_lower()
      if self.slide_media_refs_by_part.get(owner_key) is Some(per_slide) {
        count -= per_slide.get(tkey).unwrap_or(0)
      }
    }
  }
  for del_part in state.pending_deleted_parts() {
    let owner_key = del_part.to_lower()
    if self.slide_media_refs_by_part.get(owner_key) is Some(per_slide) {
      count -= per_slide.get(tkey).unwrap_or(0)
    }
    if self.non_slide_media_refs_by_part.get(owner_key) is Some(per_part) {
      count -= per_part.get(tkey).unwrap_or(0)
    }
  }
  if excluding_part is Some(raw_excl) {
    let excl_key = @opc.normalize_part_name(raw_excl)
    let mut already_subtracted = false
    for loaded_id in state.loaded_slide_ids() {
      if state.slide_by_id(loaded_id) is Some(slot) &&
        @opc.normalize_part_name(slot.part_path) == excl_key {
        already_subtracted = true
        break
      }
    }
    if !already_subtracted {
      for del_part in state.pending_deleted_parts() {
        if @opc.normalize_part_name(del_part) == excl_key {
          already_subtracted = true
          break
        }
      }
    }
    if !already_subtracted {
      if self.slide_media_refs_by_part.get(excl_key) is Some(per_slide) {
        count -= per_slide.get(tkey).unwrap_or(0)
      }
      if self.non_slide_media_refs_by_part.get(excl_key) is Some(per_part) {
        count -= per_part.get(tkey).unwrap_or(0)
      }
    }
  }
  if count < 0 {
    0
  } else {
    count
  }
}

///|
/// Count total references to `target_part` across ALL non-slide OPC `.rels` parts,
/// unloaded slide `.rels` parts, and live loaded slide `SlideData.rels`.
/// Never decodes unloaded slide XMLs or media bytes.
pub fn PptxContainer::count_media_references(
  self : PptxContainer,
  state : @model.PresentationState,
  target_part : String,
  exclude_slide_id~ : @base.NodeId? = None,
  exclude_shape_id~ : UInt32? = None,
) -> Int32 raise @base.CoreError {
  let target_key = target_part.to_lower()
  let mut count = self.external_media_references(state, target_part)
  for loaded_id in state.loaded_slide_ids() {
    guard state.slide_by_id(loaded_id) is Some(slot) &&
      slot.loaded is Some(data) else {
      continue
    }
    let mut slide_refs = 0
    for rel in data.rels {
      if !rel.external && rel.target_part.to_lower() == target_key {
        slide_refs += 1
      }
    }
    if exclude_slide_id == Some(loaded_id) {
      if exclude_shape_id is Some(excl_sid) &&
        data.shape_by_id(excl_sid)
        is Some({ kind: @model.Picture(rel_id~, target_part=tp), .. }) &&
        tp.to_lower() == target_key {
        let mut rel_still_used = false
        for non_pic_rid in data.non_pic_rel_ids {
          if non_pic_rid == rel_id {
            rel_still_used = true
            break
          }
        }
        if !rel_still_used {
          for shape in data.shapes {
            if shape.shape_id == excl_sid {
              continue
            }
            match shape.kind {
              @model.Picture(rel_id=other_rel, ..)
              | @model.Chart(rel_id=other_rel, ..) =>
                if other_rel == rel_id {
                  rel_still_used = true
                  break
                }
              _ => ()
            }
          }
        }
        if !rel_still_used && slide_refs > 0 {
          slide_refs -= 1
        }
      }
    }
    count += slide_refs
  }
  count
}

///|
/// Return all chart part paths in the OPC package bound to `embedded_xlsx_part`
/// (case-insensitive), scanning only `*/charts/_rels/*.rels` (`O(#charts)`).
pub fn PptxContainer::chart_parts_for_embedded_xlsx(
  self : PptxContainer,
  embedded_xlsx_part : String,
) -> ReadOnlyArray[String] raise @base.CoreError {
  let xlsx_key = embedded_xlsx_part.to_lower()
  let seen : Map[String, String] = Map([])
  let keys : Array[String] = []
  for part_name in self.opc.part_names() {
    let lower = part_name.to_lower()
    if !lower.has_suffix(".rels") || !lower.contains("charts/_rels/") {
      continue
    }
    guard @opc.owner_for_rels_path(part_name) is Some(owner) &&
      !owner.is_empty() else {
      continue
    }
    let rels = self.opc.relationships_for(owner)
    for rel in rels {
      if !rel.external && rel.target.to_lower() == xlsx_key {
        let okey = owner.to_lower()
        if !seen.contains(okey) {
          seen[okey] = owner
          keys.push(okey)
        }
        break
      }
    }
  }
  keys.sort()
  let out : Array[String] = Array(capacity=keys.length())
  for k in keys {
    out.push(seen[k])
  }
  ReadOnlyArray::from_array(out)
}

///|
/// Return all chart part paths bound to `embedded_xlsx_part` across BOTH the baseline
/// OPC package and staged `state.pending_part_overrides()`, excluding deleted charts.
pub fn PptxContainer::chart_parts_for_embedded_xlsx_in_state(
  self : PptxContainer,
  state : @model.PresentationState,
  embedded_xlsx_part : String,
) -> ReadOnlyArray[String] raise @base.CoreError {
  let xlsx_key = embedded_xlsx_part.to_lower()
  let seen : Map[String, String] = Map([])
  let keys : Array[String] = []
  let overridden_rels : Map[String, Bool] = Map([])
  for pair in state.pending_part_overrides() {
    let lower = pair.0.to_lower()
    if !lower.has_suffix(".rels") || !lower.contains("charts/_rels/") {
      continue
    }
    overridden_rels[lower] = true
    guard @opc.owner_for_rels_path(pair.0) is Some(owner) &&
      !owner.is_empty() &&
      !state.is_part_deleted(owner) else {
      continue
    }
    let (rels, _) = parse_rels_bytes(owner, pair.1)
    for rel in rels {
      if !rel.external && rel.target.to_lower() == xlsx_key {
        let okey = owner.to_lower()
        if !seen.contains(okey) {
          seen[okey] = owner
          keys.push(okey)
        }
        break
      }
    }
  }
  for part_name in self.opc.part_names() {
    let lower = part_name.to_lower()
    if !lower.has_suffix(".rels") ||
      !lower.contains("charts/_rels/") ||
      overridden_rels.contains(lower) ||
      state.is_part_deleted(lower) {
      continue
    }
    guard @opc.owner_for_rels_path(part_name) is Some(owner) &&
      !owner.is_empty() &&
      !state.is_part_deleted(owner) else {
      continue
    }
    let rels = self.opc.relationships_for(owner)
    for rel in rels {
      if !rel.external && rel.target.to_lower() == xlsx_key {
        let okey = owner.to_lower()
        if !seen.contains(okey) {
          seen[okey] = owner
          keys.push(okey)
        }
        break
      }
    }
  }
  keys.sort()
  let out : Array[String] = Array(capacity=keys.length())
  for k in keys {
    out.push(seen[k])
  }
  ReadOnlyArray::from_array(out)
}

///|
/// Return 0-based indices of all slides referencing any part path in `part_paths`
/// (case-insensitive) via loaded `SlideData.rels` or unloaded slide `.rels`
/// without decoding unloaded slide XMLs.
pub fn PptxContainer::find_slides_referencing_parts(
  self : PptxContainer,
  state : @model.PresentationState,
  part_paths : ReadOnlyArray[String],
) -> ReadOnlyArray[Int32] raise @base.CoreError {
  let targets : Map[String, Bool] = Map([])
  for p in part_paths {
    targets[p.to_lower()] = true
  }
  if targets.is_empty() {
    return ReadOnlyArray::from_array([])
  }
  let out : Array[Int32] = []
  let count = state.slide_count()
  for idx in 0..<count {
    guard state.slide_at(idx) is Some(slot) else { continue }
    let mut matched = false
    match slot.loaded {
      Some(data) =>
        for rel in data.rels {
          if !rel.external && targets.contains(rel.target_part.to_lower()) {
            matched = true
            break
          }
        }
      None =>
        for rel in self.opc.relationships_for(slot.part_path) {
          if !rel.external && targets.contains(rel.target.to_lower()) {
            matched = true
            break
          }
        }
    }
    if matched {
      out.push(idx)
    }
  }
  ReadOnlyArray::from_array(out)
}
