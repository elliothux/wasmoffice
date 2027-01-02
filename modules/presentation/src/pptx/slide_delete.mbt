///|
/// Authoritative OPC slide deletion preparation and execution:
/// exclusive-part & shared-media refcounting, inbound hyperlink stripping,
/// pre-delete hydration of affected unloaded source slides, and atomic commit.

///|
/// Prepared payload committed atomically by `PresentationSession::delete_slide`.
pub(all) struct PreparedSlideDelete {
  slide_id : @base.NodeId
  deleted_parts : ReadOnlyArray[String]
  media_external_refs : ReadOnlyArray[(String, Int32)]
  part_overrides : ReadOnlyArray[(String, Bytes)]
  removed_slide_rels : ReadOnlyArray[(@base.NodeId, ReadOnlyArray[String])]
  hydrated_affected_slides : ReadOnlyArray[
    (@base.NodeId, @model.SlideData, String?, String?),
  ]
}

///|
/// Verify EVERY occurrence of `deleted_rids` (and any non-managed relationship ref)
/// in `ppt/presentation.xml` either resides in a known surgically-cleaned location
/// (`<p:presentation>/<p:sldIdLst>/<p:sldId r:id="..."/>` or
/// `<p:presentation>/<p:custShowLst>/<p:custShow>/<p:sldLst>/<p:sld r:id="..."/>`
/// referencing a deleted or surviving slide relationship)
/// or resolves to a surviving relationship in `surviving_pres_rids`.
/// Any unsupported or unresolvable reference fails closed pre-commit.
fn check_presentation_slide_refs_removable(
  pres_part : String,
  deleted_slide_part : String,
  pres_doc : @xml.XmlDocument,
  deleted_rids : Map[String, Bool],
  surviving_pres_rids : Map[String, Bool],
  surviving_slide_rids : Map[String, Bool],
) -> Unit raise @base.CoreError {
  let root = pres_doc.root()
  let nodes = pres_doc.nodes()
  let sld_id_lst_id = first_child(pres_doc, root.id, P_NS, "sldIdLst")
  for node in nodes {
    for attr in node.attributes {
      if @xml.normalize_ooxml_uri(attr.namespace_uri) != R_NS ||
        attr.value.is_empty() {
        continue
      }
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
        if !deleted_rids.contains(attr.value) &&
          !surviving_slide_rids.contains(attr.value) {
          raise @base.UnsupportedConstruct(
            reason="slide_has_unsupported_inbound_reference: '\{pres_part}' custShow references invalid or non-slide relationship '\{attr.value}' via <\{node.qualified_name}> @\{attr.qualified_name}",
          )
        }
        continue
      }
      if deleted_rids.contains(attr.value) {
        raise @base.UnsupportedConstruct(
          reason="slide_has_unsupported_inbound_reference: '\{pres_part}' references '\{deleted_slide_part}' via <\{node.qualified_name}> @\{attr.qualified_name}=\"\{attr.value}\"",
        )
      }
      if !surviving_pres_rids.contains(attr.value) {
        raise @base.UnsupportedConstruct(
          reason="slide_has_unsupported_inbound_reference: '\{pres_part}' has unresolvable relationship '\{attr.value}' via <\{node.qualified_name}> @\{attr.qualified_name}",
        )
      }
    }
  }
}

///|
/// Verify EVERY occurrence of `dead_rel_ids` in `owner_part`'s XML is a safe removable
/// `<a:hlinkClick r:id="..."/>` or `<a:hlinkMouseOver r:id="..."/>` element (and that each
/// dead rel ID actually appears on at least one removable hyperlink element), then surgically
/// remove those elements while preserving all text, shapes, formatting, and unrelated XML.
fn strip_safe_slide_hyperlinks_xml(
  owner_part : String,
  deleted_slide_part : String,
  raw_bytes : Bytes,
  dead_rel_ids : Array[String],
) -> Bytes raise @base.CoreError {
  let dead_set : Map[String, Bool] = Map([])
  let hits : Map[String, Int32] = Map([])
  for rid in dead_rel_ids {
    dead_set[rid] = true
    hits[rid] = 0
  }
  let doc = @xml.XmlDocument::parse_bytes(raw_bytes)
  let nodes = doc.nodes()
  let remove_node_ids : Map[Int32, Bool] = Map([])
  let remove_order : Array[Int32] = []
  for node in nodes {
    let mut matched_safe_hlink = false
    for attr in node.attributes {
      if @xml.normalize_ooxml_uri(attr.namespace_uri) != R_NS {
        continue
      }
      if !dead_set.contains(attr.value) {
        continue
      }
      if (is_a(node, "hlinkClick") || is_a(node, "hlinkMouseOver")) &&
        attr.local_name == "id" {
        hits[attr.value] = hits.get(attr.value).unwrap_or(0) + 1
        matched_safe_hlink = true
      } else {
        raise @base.UnsupportedConstruct(
          reason="slide_has_unsupported_inbound_reference: '\{owner_part}' references '\{deleted_slide_part}' via <\{node.qualified_name}> @\{attr.qualified_name}=\"\{attr.value}\"",
        )
      }
    }
    if matched_safe_hlink && !remove_node_ids.contains(node.id) {
      remove_node_ids[node.id] = true
      remove_order.push(node.id)
    }
  }
  for rid in dead_rel_ids {
    if hits.get(rid).unwrap_or(0) <= 0 {
      raise @base.UnsupportedConstruct(
        reason="slide_has_unsupported_inbound_reference: '\{owner_part}' has slide relationship '\{rid}' to '\{deleted_slide_part}' with no removable hyperlink element",
      )
    }
  }
  let patches : Array[@xml.XmlPatch] = []
  for nid in remove_order {
    let mut cur = nodes[nid].parent
    let mut covered = false
    while cur >= 0 {
      if remove_node_ids.contains(cur) {
        covered = true
        break
      }
      cur = nodes[cur].parent
    }
    if !covered {
      let n = nodes[nid]
      patches.push(
        @xml.XmlPatch::new(start=n.raw_start, end=n.raw_end, replacement=""),
      )
    }
  }
  let patched = @xml.apply_text_patches(doc.source(), patches)
  @utf8.encode(patched)
}

///|
/// Prepare deletion of `slide_id`, computing exclusively-owned slide/notes/comments/chart/
/// embedding parts, external media reference counts, atomic inbound hyperlink cleanup,
/// and pre-delete hydration payloads for any unloaded affected source slides
/// (or failing closed on any unsupported inbound reference).
/// Runs in `O(#rels_of_deleted_slide + #inbound_refs_to_deleted_slide)` amortized (`O(1)`
/// for independent slides) after one-time lazy `RelIndex` and `PresRefIndex` initialization;
/// full `presentation.xml` / `.rels` surgical rewrite remains deferred to the `save()` boundary.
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
  self.ensure_rel_index()
  self.sync_rels_overlay(state)
  let inspected_owners : Map[String, Bool] = Map([])
  let deleted_parts : Array[String] = []
  let deleted_set : Map[String, Bool] = Map([])
  let target_slide_key = norm_part_key(slot.part_path)
  deleted_set[target_slide_key] = true
  inspected_owners[target_slide_key] = true
  let add_deleted = (p : String) => {
    let k = norm_part_key(p)
    if !deleted_set.contains(k) {
      deleted_set[k] = true
      deleted_parts.push(p)
    }
  }
  let slide_rels_path = @opc.rels_path_for_part(slot.part_path)
  add_deleted(slide_rels_path)
  let target_rels = self.live_outbound_rels_for_owner(state, slot.part_path)
  let deleted_charts : Array[String] = []
  let media_candidates : Map[String, String] = Map([])
  for rel in target_rels {
    cancel.check()
    let (_, canonical_kind, tkey) = rel
    let target_canonical = self.canonical_part_path(state, tkey)
    if is_media_rel_info(canonical_kind, target_canonical, false) {
      media_candidates[tkey] = target_canonical
      continue
    }
    if canonical_kind == CHART_REL {
      if !deleted_set.contains(tkey) &&
        !self.has_surviving_inbound_ref(
          state,
          tkey,
          deleted_set,
          inspected_owners,
          ignore_self=true,
        ) {
        add_deleted(target_canonical)
        add_deleted(@opc.rels_path_for_part(target_canonical))
        deleted_charts.push(target_canonical)
      }
      continue
    }
    if canonical_kind == NOTES_SLIDE_REL || canonical_kind == COMMENTS_REL {
      if !deleted_set.contains(tkey) &&
        !self.has_surviving_inbound_ref(
          state,
          tkey,
          deleted_set,
          inspected_owners,
          ignore_self=true,
        ) {
        add_deleted(target_canonical)
        add_deleted(@opc.rels_path_for_part(target_canonical))
        inspected_owners[tkey] = true
        for nrel in self.live_outbound_rels_for_owner(state, target_canonical) {
          let (_, nkind, ntkey) = nrel
          let ntarget = self.canonical_part_path(state, ntkey)
          if is_media_rel_info(nkind, ntarget, false) {
            media_candidates[ntkey] = ntarget
          }
        }
      }
    }
  }
  // Remove exclusively-owned chart embeddings / styles / color styles via inbound index.
  for chart_part in deleted_charts {
    cancel.check()
    let ckey = norm_part_key(chart_part)
    inspected_owners[ckey] = true
    for crel in self.live_outbound_rels_for_owner(state, chart_part) {
      let (_, ckind, ctkey) = crel
      let ctarget = self.canonical_part_path(state, ctkey)
      if is_media_rel_info(ckind, ctarget, false) {
        media_candidates[ctkey] = ctarget
      } else if is_chart_auxiliary_rel_info(ckind, ctarget, false) &&
        !self.has_surviving_inbound_ref(
          state,
          ctkey,
          deleted_set,
          inspected_owners,
          ignore_self=true,
        ) {
        add_deleted(ctarget)
      }
    }
  }
  // P0-05: Check ALL surviving inbound references pointing to `deleted_slide_part`
  // BEFORE committing the transaction!
  let main_key = norm_part_key(self.main_part)
  let slide_inbound = self.live_inbound_refs_for_target(
    state,
    target_slide_key,
    excluded_owners=deleted_set,
  )
  let part_overrides : Array[(String, Bytes)] = []
  let removed_slide_rels : Array[(@base.NodeId, ReadOnlyArray[String])] = []
  let unloaded_affected_slots : Array[@model.SlideSlot] = []
  let deleted_pres_rids : Map[String, Bool] = Map([(slot.rel_id, true)])
  for pair in slide_inbound {
    cancel.check()
    let (okey, owner_rels) = pair
    inspected_owners[okey] = true
    if okey == main_key {
      for r in owner_rels {
        if r.1 != SLIDE_REL {
          raise @base.UnsupportedConstruct(
            reason="slide_has_unsupported_inbound_reference: '\{self.main_part}' references '\{slot.part_path}' via non-slide relationship '\{r.0}' (\{r.1})",
          )
        }
        deleted_pres_rids[r.0] = true
      }
      continue
    }
    guard !okey.is_empty() && state.slide_by_part_path(okey) is Some(k_slot) else {
      let owner_display = if okey.is_empty() {
        "_rels/.rels"
      } else {
        self.canonical_part_path(state, okey)
      }
      raise @base.UnsupportedConstruct(
        reason="slide_has_unsupported_inbound_reference: non-slide part '\{owner_display}' references '\{slot.part_path}'",
      )
    }
    let seen_rids : Map[String, Bool] = Map([])
    let dead_rel_ids : Array[String] = []
    for r in owner_rels {
      if r.1 != SLIDE_REL {
        raise @base.UnsupportedConstruct(
          reason="slide_has_unsupported_inbound_reference: '\{k_slot.part_path}' references '\{slot.part_path}' via unsupported relationship '\{r.0}' (\{r.1})",
        )
      }
      if !seen_rids.contains(r.0) {
        seen_rids[r.0] = true
        dead_rel_ids.push(r.0)
      }
    }
    dead_rel_ids.sort()
    let slide_k_raw = read_live_part_bytes(self.opc, state, k_slot.part_path)
    let patched_slide_k = strip_safe_slide_hyperlinks_xml(
      k_slot.part_path,
      slot.part_path,
      slide_k_raw,
      dead_rel_ids,
    )
    let k_rels_path = @opc.rels_path_for_part(k_slot.part_path)
    let k_rels_raw = read_live_part_bytes(self.opc, state, k_rels_path)
    let omit_ids : Map[String, Bool] = Map([])
    for rid in dead_rel_ids {
      omit_ids[rid] = true
    }
    let patched_k_rels = rewrite_rels_xml_surgical(
      k_rels_raw,
      Map([]),
      omit_ids,
    )
    part_overrides.push((k_slot.part_path, patched_slide_k))
    part_overrides.push((k_rels_path, patched_k_rels))
    removed_slide_rels.push(
      (k_slot.slide_id, ReadOnlyArray::from_array(dead_rel_ids)),
    )
    if !dead_rel_ids.is_empty() && k_slot.loaded is None {
      unloaded_affected_slots.push(k_slot)
    }
  }
  cancel.check()
  inspected_owners[main_key] = true
  let main_rels_path = @opc.rels_path_for_part(self.main_part)
  if state.pending_part_override(self.main_part) is None &&
    state.pending_part_override(main_rels_path) is None {
    let idx = self.ensure_pres_ref_index()
    if idx.static_error is Some(reason) {
      raise @base.UnsupportedConstruct(reason~)
    }
    for rid, _ in deleted_pres_rids {
      if idx.other_refs_by_rid.get(rid) is Some((nq, aq)) {
        raise @base.UnsupportedConstruct(
          reason="slide_has_unsupported_inbound_reference: '\{self.main_part}' references '\{slot.part_path}' via <\{nq}> @\{aq}=\"\{rid}\"",
        )
      }
    }
    for entry in idx.other_slide_refs {
      let (rid, tkey, nq, aq) = entry
      if state.is_part_deleted(tkey) {
        raise @base.UnsupportedConstruct(
          reason="slide_has_unsupported_inbound_reference: '\{self.main_part}' references '\{self.canonical_part_path(state, tkey)}' via <\{nq}> @\{aq}=\"\{rid}\"",
        )
      }
    }
  } else {
    let live_parts_after_delete = collect_live_slide_parts(state)
    live_parts_after_delete.remove(target_slide_key)
    let prev_deleted_parts : Map[String, Bool] = Map([])
    for p in state.pending_deleted_parts() {
      prev_deleted_parts[norm_part_key(p)] = true
    }
    let surviving_pres_rids : Map[String, Bool] = Map([])
    let surviving_slide_rids : Map[String, Bool] = Map([])
    for s in state.to_array() {
      if s.slide_id != slide_id {
        surviving_pres_rids[s.rel_id] = true
        surviving_slide_rids[s.rel_id] = true
      }
    }
    for rel in collect_part_rels(self.opc, state, self.main_part) {
      if deleted_pres_rids.contains(rel.id) {
        continue
      }
      if rel.canonical_kind == SLIDE_REL {
        if rel.external {
          surviving_slide_rids[rel.id] = true
          surviving_pres_rids[rel.id] = true
        } else {
          let tkey = norm_part_key(rel.target)
          if live_parts_after_delete.contains(tkey) {
            surviving_slide_rids[rel.id] = true
            surviving_pres_rids[rel.id] = true
          } else if prev_deleted_parts.contains(tkey) {
            deleted_pres_rids[rel.id] = true
          }
        }
        continue
      }
      surviving_pres_rids[rel.id] = true
    }
    let pres_doc = match state.pending_part_override(self.main_part) {
      Some(bytes) => @xml.XmlDocument::parse_bytes(bytes)
      None => self.pres_xml
    }
    check_presentation_slide_refs_removable(
      self.main_part,
      slot.part_path,
      pres_doc,
      deleted_pres_rids,
      surviving_pres_rids,
      surviving_slide_rids,
    )
  }
  // P1-07: Hydrate ONLY unloaded inbound-hyperlink source slides from their
  // ORIGINAL pre-delete bytes in `state` AFTER all safety checks pass, keeping
  // independent slide deletes strictly zero-decode (`decoded_slide_parts == 0`).
  let hydrated_affected_slides : Array[
    (@base.NodeId, @model.SlideData, String?, String?),
  ] = []
  for k_slot in unloaded_affected_slots {
    cancel.check()
    let k_idx = state.locate_slide(k_slot.slide_id).unwrap()
    let (k_data, k_layout) = self.load_slide(state, k_idx)
    let k_master = match k_layout {
      Some(lp) => self.master_part_for_layout(lp)
      None => k_slot.master_part
    }
    hydrated_affected_slides.push(
      (k_slot.slide_id, k_data, k_layout, k_master),
    )
  }
  let media_refs : Array[(String, Int32)] = []
  let media_keys : Array[String] = []
  for k, _ in media_candidates {
    media_keys.push(k)
  }
  media_keys.sort()
  for k in media_keys {
    let media_part = media_candidates[k]
    let ext : Int32 = if self.has_surviving_external_media_ref(
        state, k, deleted_set, inspected_owners,
      ) {
      1
    } else {
      0
    }
    media_refs.push((media_part, ext))
  }
  self.last_delete_inspected_owners = inspected_owners.length()
  {
    slide_id,
    deleted_parts: ReadOnlyArray::from_array(deleted_parts),
    media_external_refs: ReadOnlyArray::from_array(media_refs),
    part_overrides: ReadOnlyArray::from_array(part_overrides),
    removed_slide_rels: ReadOnlyArray::from_array(removed_slide_rels),
    hydrated_affected_slides: ReadOnlyArray::from_array(
      hydrated_affected_slides,
    ),
  }
}

///|
/// Unified authoritative codec entry for deleting `slide_id`:
/// checks cancellation, `EditStructure` permission, digital-signature lock, and budget,
/// prepares exclusive/shared part cleanup and inbound hyperlink stripping, hydrates ONLY
/// unloaded affected source slides on `editor` before commit so baseline/undo/replay remain
/// consistent, and commits atomically via `PresentationSession::delete_slide`.
pub fn PptxContainer::delete_slide(
  self : PptxContainer,
  editor : @edit.PresentationSession,
  slide_id : @base.NodeId,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @model.PresentationState raise @base.CoreError {
  cancel.check()
  permissions.require(
    @base.Permission::EditStructure,
    detail="delete_slide requires EditStructure permission",
  )
  let state = editor.state()
  if state.is_signed() {
    raise @base.PermissionDenied(
      permission=@base.Permission::EditContent,
      detail="OPC package is digitally signed",
    )
  }
  if budget is Some(b) {
    @base.BudgetUsage::new(b).check_ops(1)
  }
  let prep = self.prepare_delete_slide(state, slide_id, cancel~)
  if budget is Some(b) {
    let usage = @base.BudgetUsage::new(b)
    let mut override_bytes = 0
    for pair in prep.part_overrides {
      if override_bytes > 0x7fffffff - pair.1.length() {
        raise @base.BudgetExceeded(
          kind="bytes",
          actual=0x7fffffff,
          limit=b.max_bytes(),
        )
      }
      override_bytes += pair.1.length()
    }
    usage.check_all(
      ops=1,
      nodes=0,
      bytes=override_bytes,
      resources=prep.part_overrides.length(),
    )
  }
  for entry in prep.hydrated_affected_slides {
    cancel.check()
    let (sid, data, layout_part, master_part) = entry
    editor.hydrate_slide(sid, data, layout_part~, master_part~)
  }
  match budget {
    Some(b) =>
      editor.delete_slide(
        slide_id,
        prep.deleted_parts,
        prep.media_external_refs,
        part_overrides=prep.part_overrides,
        removed_slide_rels=prep.removed_slide_rels,
        permissions~,
        budget=b,
        cancel~,
      )
    None =>
      editor.delete_slide(
        slide_id,
        prep.deleted_parts,
        prep.media_external_refs,
        part_overrides=prep.part_overrides,
        removed_slide_rels=prep.removed_slide_rels,
        permissions~,
        cancel~,
      )
  }
}
