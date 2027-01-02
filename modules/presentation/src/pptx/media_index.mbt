///|
/// Lazy bidirectional OPC relationship index, incrementally-synced in-session `.rels` overlay,
/// media reference queries, and chart/slide discovery helpers for `PptxContainer`.
///
/// The baseline OPC bidirectional index (`inbound_refs_by_target`, `outbound_rels_by_owner`)
/// is built ONCE lazily on first structural delete or media-reference query, covering ALL
/// `.rels` parts in the OPC package (slides, masters, layouts, notes, comments, charts,
/// diagrams, presentation, root). In-session `PresentationState` mutations
/// (`pending_rels_overrides`, `pending_deleted_parts`, loaded/dirty slide `rels`, and newly
/// added/duplicated slides) are folded in incrementally so repeated `delete_slide` /
/// `delete_shape` queries run in `O(#rels_of_deleted_slide + #inbound_refs_to_deleted_slide)`
/// without rescanning the deck or OPC package.

///|
fn norm_part_key(part_path : String) -> String {
  if part_path.is_empty() || part_path == "/" {
    ""
  } else if part_path.has_prefix("/") {
    part_path[1:].to_owned().to_lower()
  } else {
    part_path.to_lower()
  }
}

///|
fn add_owner_to_inbound(
  inbound : Map[String, Map[String, Array[(String, String)]]],
  owner_key : String,
  outbound : Array[(String, String, String)],
) -> Unit {
  for entry in outbound {
    let (rid, rtype, tkey) = entry
    let by_owner = match inbound.get(tkey) {
      Some(m) => m
      None => {
        let m : Map[String, Array[(String, String)]] = Map([])
        inbound[tkey] = m
        m
      }
    }
    match by_owner.get(owner_key) {
      Some(list) => list.push((rid, rtype))
      None => by_owner[owner_key] = [(rid, rtype)]
    }
  }
}

///|
fn remove_owner_from_inbound(
  inbound : Map[String, Map[String, Array[(String, String)]]],
  owner_key : String,
  outbound : Array[(String, String, String)],
) -> Unit {
  for entry in outbound {
    let tkey = entry.2
    if inbound.get(tkey) is Some(by_owner) {
      by_owner.remove(owner_key)
      if by_owner.is_empty() {
        inbound.remove(tkey)
      }
    }
  }
}

///|
/// Lazily built index of non-`sldIdLst` relationship references inside the immutable
/// baseline `ppt/presentation.xml`.
///
/// Built AT MOST ONCE on first `prepare_delete_slide` when `self.main_part` and its `.rels`
/// have no staged overrides. Subsequent `prepare_delete_slide` calls validate presentation
/// references in `O(#aliases_to_deleted_slide)` (typically `O(1)`).
priv struct PresRefIndex {
  static_error : String?
  other_refs_by_rid : Map[String, (String, String)]
  other_slide_refs : Array[(String, String, String, String)]
}

///|
fn PptxContainer::ensure_pres_ref_index(
  self : PptxContainer,
) -> PresRefIndex raise @base.CoreError {
  if self.pres_ref_index is Some(existing) {
    return existing
  }
  let pres_rels_by_id : Map[String, (String, Bool, String)] = Map([])
  for rel in self.opc.relationships_for(self.main_part) {
    let tkey = if rel.external { "" } else { norm_part_key(rel.target) }
    pres_rels_by_id[rel.id] = (rel.canonical_kind, rel.external, tkey)
  }
  let root = self.pres_xml.root()
  let nodes = self.pres_xml.nodes()
  let sld_id_lst_id = first_child(self.pres_xml, root.id, P_NS, "sldIdLst")
  let mut static_error : String? = None
  let other_refs_by_rid : Map[String, (String, String)] = Map([])
  let other_slide_refs : Array[(String, String, String, String)] = []
  for node in nodes {
    for attr in node.attributes {
      if @xml.normalize_ooxml_uri(attr.namespace_uri) != R_NS ||
        attr.value.is_empty() {
        continue
      }
      let rid = attr.value
      let in_sld_id_lst = attr.local_name == "id" &&
        is_p(node, "sldId") &&
        sld_id_lst_id is Some(lst_id) &&
        node.parent == lst_id
      if in_sld_id_lst {
        continue
      }
      let mut in_cust_show = false
      if attr.local_name == "id" && is_p(node, "sld") && node.parent >= 0 {
        let p1 = nodes[node.parent]
        if is_p(p1, "sldLst") && p1.parent >= 0 {
          let p2 = nodes[p1.parent]
          if is_p(p2, "custShow") && p2.parent >= 0 {
            let p3 = nodes[p2.parent]
            if is_p(p3, "custShowLst") && p3.parent == root.id {
              in_cust_show = true
            }
          }
        }
      }
      if in_cust_show {
        let valid_cust_show = match pres_rels_by_id.get(rid) {
          Some((kind, external, tkey)) =>
            kind == SLIDE_REL &&
            (external || self.initial_slide_parts.contains(tkey))
          None => false
        }
        if !valid_cust_show && static_error is None {
          static_error = Some(
            "slide_has_unsupported_inbound_reference: '\{self.main_part}' custShow references invalid or non-slide relationship '\{rid}' via <\{node.qualified_name}> @\{attr.qualified_name}",
          )
        }
        continue
      }
      match pres_rels_by_id.get(rid) {
        None =>
          if static_error is None {
            static_error = Some(
              "slide_has_unsupported_inbound_reference: '\{self.main_part}' has unresolvable relationship '\{rid}' via <\{node.qualified_name}> @\{attr.qualified_name}",
            )
          }
        Some((kind, external, tkey)) =>
          if kind == SLIDE_REL &&
            !external &&
            !self.initial_slide_parts.contains(tkey) {
            if static_error is None {
              static_error = Some(
                "slide_has_unsupported_inbound_reference: '\{self.main_part}' has unresolvable relationship '\{rid}' via <\{node.qualified_name}> @\{attr.qualified_name}",
              )
            }
          } else if !other_refs_by_rid.contains(rid) {
            other_refs_by_rid[rid] = (node.qualified_name, attr.qualified_name)
            if kind == SLIDE_REL && !external {
              other_slide_refs.push(
                (rid, tkey, node.qualified_name, attr.qualified_name),
              )
            }
          }
      }
    }
  }
  let idx : PresRefIndex = { static_error, other_refs_by_rid, other_slide_refs }
  self.pres_ref_index = Some(idx)
  self.pres_ref_index_builds += 1
  idx
}

///|
fn PptxContainer::ensure_rel_index(
  self : PptxContainer,
) -> Unit raise @base.CoreError {
  if self.rel_index_ready {
    return
  }
  self.canonical_part_names[""] = ""
  let all_parts = self.opc.part_names()
  for part_name in all_parts {
    self.canonical_part_names[norm_part_key(part_name)] = part_name
  }
  for part_name in all_parts {
    let lower = part_name.to_lower()
    if !lower.has_suffix(".rels") {
      continue
    }
    guard @opc.owner_for_rels_path(part_name) is Some(owner) else { continue }
    let okey = norm_part_key(owner)
    if !self.canonical_part_names.contains(okey) {
      self.canonical_part_names[okey] = owner
    }
    let rels = if owner.is_empty() {
      self.opc.root_relationships()
    } else {
      self.opc.relationships_for(owner)
    }
    let outbound : Array[(String, String, String)] = []
    for rel in rels {
      if rel.external {
        continue
      }
      let tkey = norm_part_key(rel.target)
      if !self.canonical_part_names.contains(tkey) {
        self.canonical_part_names[tkey] = rel.target
      }
      outbound.push((rel.id, rel.canonical_kind, tkey))
    }
    self.outbound_rels_by_owner[okey] = outbound
    add_owner_to_inbound(self.inbound_refs_by_target, okey, outbound)
  }
  self.rel_index_ready = true
  self.rel_index_builds += 1
}

///|
fn PptxContainer::sync_rels_overlay(
  self : PptxContainer,
  state : @model.PresentationState,
) -> Unit raise @base.CoreError {
  if state.pending_rels_override_count() == 0 &&
    self.overlay_rels_by_owner.is_empty() {
    return
  }
  let live_owners : Map[String, Bool] = Map([])
  for pair in state.pending_rels_overrides() {
    let (rels_path, bytes) = pair
    guard @opc.owner_for_rels_path(rels_path) is Some(owner) else { continue }
    let okey = norm_part_key(owner)
    live_owners[okey] = true
    self.overlay_canonical_owners[okey] = owner
    if !okey.is_empty() && !self.canonical_part_names.contains(okey) {
      self.canonical_part_names[okey] = owner
    }
    match self.overlay_rels_by_owner.get(okey) {
      Some((prev_bytes, _)) if prev_bytes == bytes => continue
      Some((_, prev_outbound)) =>
        remove_owner_from_inbound(
          self.overlay_inbound_by_target,
          okey,
          prev_outbound,
        )
      None => ()
    }
    let (parsed, _) = parse_rels_bytes(owner, bytes)
    let outbound : Array[(String, String, String)] = []
    for rel in parsed {
      if rel.external {
        continue
      }
      let tkey = norm_part_key(rel.target)
      if !self.canonical_part_names.contains(tkey) {
        self.canonical_part_names[tkey] = rel.target
      }
      outbound.push((rel.id, rel.canonical_kind, tkey))
    }
    self.overlay_rels_by_owner[okey] = (bytes, outbound)
    add_owner_to_inbound(self.overlay_inbound_by_target, okey, outbound)
  }
  let stale : Array[String] = []
  for okey, _ in self.overlay_rels_by_owner {
    if !live_owners.contains(okey) {
      stale.push(okey)
    }
  }
  for okey in stale {
    if self.overlay_rels_by_owner.get(okey) is Some((_, prev_outbound)) {
      remove_owner_from_inbound(
        self.overlay_inbound_by_target,
        okey,
        prev_outbound,
      )
    }
    self.overlay_rels_by_owner.remove(okey)
    self.overlay_canonical_owners.remove(okey)
  }
}

///|
fn PptxContainer::canonical_part_path(
  self : PptxContainer,
  state : @model.PresentationState,
  norm_key : String,
) -> String {
  if norm_key.is_empty() {
    return ""
  }
  if state.slide_by_part_path(norm_key) is Some(slot) {
    return slot.part_path
  }
  if self.overlay_canonical_owners.get(norm_key) is Some(p) {
    return p
  }
  if self.canonical_part_names.get(norm_key) is Some(p) {
    return p
  }
  norm_key
}

///|
fn is_owner_deleted(
  state : @model.PresentationState,
  owner_key : String,
) -> Bool raise @base.CoreError {
  if !owner_key.is_empty() && state.is_part_deleted(owner_key) {
    return true
  }
  let rels_path = if owner_key.is_empty() {
    "_rels/.rels"
  } else {
    @opc.rels_path_for_part(owner_key)
  }
  state.is_part_deleted(rels_path)
}

///|
fn PptxContainer::live_outbound_rels_for_owner(
  self : PptxContainer,
  state : @model.PresentationState,
  owner_part : String,
) -> Array[(String, String, String)] raise @base.CoreError {
  let okey = norm_part_key(owner_part)
  if is_owner_deleted(state, okey) {
    return []
  }
  if !okey.is_empty() &&
    state.slide_by_part_path(okey) is Some(slot) &&
    slot.loaded is Some(data) {
    let out : Array[(String, String, String)] = []
    for rel in data.rels {
      if !rel.external {
        let tkey = norm_part_key(rel.target_part)
        if !self.canonical_part_names.contains(tkey) {
          self.canonical_part_names[tkey] = rel.target_part
        }
        out.push((rel.id, rel.rel_type, tkey))
      }
    }
    return out
  }
  match self.overlay_rels_by_owner.get(okey) {
    Some((_, out)) => out
    None =>
      match self.outbound_rels_by_owner.get(okey) {
        Some(out) => out
        None => []
      }
  }
}

///|
fn PptxContainer::owner_live_rels_to_target(
  self : PptxContainer,
  state : @model.PresentationState,
  owner_key : String,
  target_key : String,
) -> Array[(String, String)] {
  if !owner_key.is_empty() &&
    state.slide_by_part_path(owner_key) is Some(slot) &&
    slot.loaded is Some(data) &&
    state.is_slide_rels_dirty(slot.slide_id) {
    let out : Array[(String, String)] = []
    for rel in data.rels {
      if !rel.external && norm_part_key(rel.target_part) == target_key {
        out.push((rel.id, rel.rel_type))
      }
    }
    return out
  }
  if self.overlay_rels_by_owner.contains(owner_key) {
    match self.overlay_inbound_by_target.get(target_key) {
      Some(by_owner) => by_owner.get(owner_key).unwrap_or([])
      None => []
    }
  } else {
    match self.inbound_refs_by_target.get(target_key) {
      Some(by_owner) => by_owner.get(owner_key).unwrap_or([])
      None => []
    }
  }
}

///|
/// Return all surviving `(norm_owner, [(rel_id, canonical_rel_type)])` pairs pointing to
/// `target_key`, excluding deleted parts and `excluded_owners`, sorted deterministically by owner.
/// Runs in `O(#inbound_refs_to_target)`.
fn PptxContainer::live_inbound_refs_for_target(
  self : PptxContainer,
  state : @model.PresentationState,
  target_key : String,
  excluded_owners~ : Map[String, Bool] = Map([]),
) -> Array[(String, Array[(String, String)])] raise @base.CoreError {
  let seen : Map[String, Bool] = Map([])
  let owner_keys : Array[String] = []
  if self.inbound_refs_by_target.get(target_key) is Some(base_map) {
    for okey, _ in base_map {
      if !excluded_owners.contains(okey) && !seen.contains(okey) {
        seen[okey] = true
        owner_keys.push(okey)
      }
    }
  }
  if self.overlay_inbound_by_target.get(target_key) is Some(ov_map) {
    for okey, _ in ov_map {
      if !excluded_owners.contains(okey) && !seen.contains(okey) {
        seen[okey] = true
        owner_keys.push(okey)
      }
    }
  }
  owner_keys.sort()
  let out : Array[(String, Array[(String, String)])] = []
  for okey in owner_keys {
    if is_owner_deleted(state, okey) {
      continue
    }
    let rels = self.owner_live_rels_to_target(state, okey, target_key)
    if !rels.is_empty() {
      out.push((okey, rels))
    }
  }
  out
}

///|
/// Fast early-exit check whether ANY surviving owner outside `excluded_owners`
/// (and optionally excluding `ignore_self`) references `target_key`.
fn PptxContainer::has_surviving_inbound_ref(
  self : PptxContainer,
  state : @model.PresentationState,
  target_key : String,
  excluded_owners : Map[String, Bool],
  inspected_owners : Map[String, Bool],
  ignore_self~ : Bool = false,
) -> Bool raise @base.CoreError {
  if self.inbound_refs_by_target.get(target_key) is Some(base_map) {
    for okey, _ in base_map {
      if excluded_owners.contains(okey) || (ignore_self && okey == target_key) {
        continue
      }
      if self.overlay_rels_by_owner.contains(okey) {
        continue
      }
      if is_owner_deleted(state, okey) {
        continue
      }
      inspected_owners[okey] = true
      let rels = self.owner_live_rels_to_target(state, okey, target_key)
      if !rels.is_empty() {
        return true
      }
    }
  }
  if self.overlay_inbound_by_target.get(target_key) is Some(ov_map) {
    for okey, _ in ov_map {
      if excluded_owners.contains(okey) || (ignore_self && okey == target_key) {
        continue
      }
      if is_owner_deleted(state, okey) {
        continue
      }
      inspected_owners[okey] = true
      let rels = self.owner_live_rels_to_target(state, okey, target_key)
      if !rels.is_empty() {
        return true
      }
    }
  }
  false
}

///|
/// Fast early-exit check whether ANY non-slide or unloaded-slide surviving owner
/// outside `excluded_owners` holds a media reference to `target_key`.
fn PptxContainer::has_surviving_external_media_ref(
  self : PptxContainer,
  state : @model.PresentationState,
  target_key : String,
  excluded_owners : Map[String, Bool],
  inspected_owners : Map[String, Bool],
) -> Bool raise @base.CoreError {
  let check_owner = (okey : String) => {
    if excluded_owners.contains(okey) || is_owner_deleted(state, okey) {
      return false
    }
    // Skip currently loaded slides: `apply_delete_slide` counts loaded slides from `SlideData.rels`.
    if !okey.is_empty() &&
      state.slide_by_part_path(okey) is Some(slot) &&
      slot.loaded is Some(_) {
      return false
    }
    inspected_owners[okey] = true
    for rel in self.owner_live_rels_to_target(state, okey, target_key) {
      if is_media_rel_info(rel.1, target_key, false) {
        return true
      }
    }
    false
  }
  if self.inbound_refs_by_target.get(target_key) is Some(base_map) {
    for okey, _ in base_map {
      if self.overlay_rels_by_owner.contains(okey) {
        continue
      }
      if check_owner(okey) {
        return true
      }
    }
  }
  if self.overlay_inbound_by_target.get(target_key) is Some(ov_map) {
    for okey, _ in ov_map {
      if check_owner(okey) {
        return true
      }
    }
  }
  false
}

///|
/// Return external media reference count for `target_part` covering ALL non-slide OPC
/// `.rels` parts (masters, layouts, notes, diagrams, root `_rels/.rels`, etc.) PLUS all
/// currently UNLOADED slides in `state`.
/// Uses the lazily built bidirectional OPC relationship index + incremental overlay
/// (`O(#inbound_refs_to_target)`).
pub fn PptxContainer::external_media_references(
  self : PptxContainer,
  state : @model.PresentationState,
  target_part : String,
  excluding_part~ : String? = None,
) -> Int32 raise @base.CoreError {
  self.ensure_rel_index()
  self.sync_rels_overlay(state)
  let tkey = norm_part_key(target_part)
  let excluded : Map[String, Bool] = Map([])
  if excluding_part is Some(raw_excl) {
    excluded[@opc.normalize_part_name(raw_excl)] = true
  }
  let mut count = 0
  let owners = self.live_inbound_refs_for_target(
    state,
    tkey,
    excluded_owners=excluded,
  )
  for pair in owners {
    let (okey, rels) = pair
    if !okey.is_empty() &&
      state.slide_by_part_path(okey) is Some(slot) &&
      slot.loaded is Some(_) {
      continue
    }
    for rel in rels {
      if is_media_rel_info(rel.1, tkey, false) {
        count += 1
      }
    }
  }
  count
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
  let target_key = norm_part_key(target_part)
  let mut count = self.external_media_references(state, target_part)
  for loaded_id in state.loaded_slide_ids() {
    guard state.slide_by_id(loaded_id) is Some(slot) &&
      slot.loaded is Some(data) else {
      continue
    }
    let mut slide_refs = 0
    for rel in data.rels {
      if !rel.external && norm_part_key(rel.target_part) == target_key {
        slide_refs += 1
      }
    }
    if exclude_slide_id == Some(loaded_id) {
      if exclude_shape_id is Some(excl_sid) &&
        data.shape_by_id(excl_sid)
        is Some({ kind: @model.Picture(rel_id~, target_part=tp), .. }) &&
        norm_part_key(tp) == target_key {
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
  let xlsx_key = norm_part_key(embedded_xlsx_part)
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
      if !rel.external && norm_part_key(rel.target) == xlsx_key {
        let okey = norm_part_key(owner)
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
  let xlsx_key = norm_part_key(embedded_xlsx_part)
  if self.rel_index_ready {
    self.sync_rels_overlay(state)
    let out : Array[String] = []
    for pair in self.live_inbound_refs_for_target(state, xlsx_key) {
      let okey = pair.0
      if okey.contains("/charts/") || okey.has_prefix("charts/") {
        out.push(self.canonical_part_path(state, okey))
      }
    }
    return ReadOnlyArray::from_array(out)
  }
  let seen : Map[String, String] = Map([])
  let keys : Array[String] = []
  let overridden_rels : Map[String, Bool] = Map([])
  for pair in state.pending_rels_overrides() {
    let lower = pair.0.to_lower()
    if !lower.contains("charts/_rels/") {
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
      if !rel.external && norm_part_key(rel.target) == xlsx_key {
        let okey = norm_part_key(owner)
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
      if !rel.external && norm_part_key(rel.target) == xlsx_key {
        let okey = norm_part_key(owner)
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
    targets[norm_part_key(p)] = true
  }
  if targets.is_empty() {
    return ReadOnlyArray::from_array([])
  }
  if self.rel_index_ready {
    self.sync_rels_overlay(state)
    let seen_idx : Map[Int32, Bool] = Map([])
    let indices : Array[Int32] = []
    for tkey, _ in targets {
      for pair in self.live_inbound_refs_for_target(state, tkey) {
        if !pair.0.is_empty() &&
          state.slide_by_part_path(pair.0) is Some(slot) &&
          state.locate_slide(slot.slide_id) is Some(idx) &&
          !seen_idx.contains(idx) {
          seen_idx[idx] = true
          indices.push(idx)
        }
      }
    }
    indices.sort()
    return ReadOnlyArray::from_array(indices)
  }
  let out : Array[Int32] = []
  let count = state.slide_count()
  for idx in 0..<count {
    guard state.slide_at(idx) is Some(slot) else { continue }
    let mut matched = false
    match slot.loaded {
      Some(data) =>
        for rel in data.rels {
          if !rel.external && targets.contains(norm_part_key(rel.target_part)) {
            matched = true
            break
          }
        }
      None =>
        for rel in self.opc.relationships_for(slot.part_path) {
          if !rel.external && targets.contains(norm_part_key(rel.target)) {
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

///|
fn PptxContainer::track_media_read(
  self : PptxContainer,
  part_path : String,
) -> Unit {
  let key = part_path.to_lower()
  if !self.decoded_media_set.contains(key) {
    self.decoded_media_set[key] = true
    self.decoded_media_parts += 1
  }
}

///|
/// Read raw media part bytes (recording `decoded_media_parts` telemetry).
pub fn PptxContainer::read_media_part(
  self : PptxContainer,
  part_path : String,
) -> Bytes raise @base.CoreError {
  let bytes = self.opc.read_part(part_path)
  self.track_media_read(part_path)
  bytes
}

///|
/// Read raw chart XML bytes (preferring staged `pending_part_overrides` when present).
pub fn PptxContainer::read_chart_bytes(
  self : PptxContainer,
  state : @model.PresentationState,
  chart_part : String,
) -> Bytes raise @base.CoreError {
  match state.pending_part_override(chart_part) {
    Some(bytes) => bytes
    None => self.opc.read_part(chart_part)
  }
}

///|
/// Read raw embedded workbook bytes (preferring staged `pending_part_overrides` when present).
pub fn PptxContainer::read_embedded_xlsx_bytes(
  self : PptxContainer,
  state : @model.PresentationState,
  embedded_xlsx_part : String,
) -> Bytes raise @base.CoreError {
  match state.pending_part_override(embedded_xlsx_part) {
    Some(bytes) => bytes
    None => self.opc.read_part(embedded_xlsx_part)
  }
}
