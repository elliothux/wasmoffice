///|
/// Stateful incremental DOCX paginator with font/environment-aware page reuse,
/// `PersistentSeq`-backed zero-copy suffix reuse, targeted NUMPAGES patching,
/// and snapshot-verified task resumption.
struct DocxPaginator {
  shape_cache : Map[ShapeCacheKey, CachedShape]
  block_index : Map[@base.NodeId, Int32]
  footnote_map : Map[UInt64, FootnoteDef]
  footnote_owner : Map[UInt64, @base.NodeId]
  block_footnote_ids : Map[@base.NodeId, Array[UInt64]]
  float_map : Map[UInt64, FloatDef]
  block_float_ids : Map[@base.NodeId, Array[UInt64]]
  sections : Array[SectionLayoutSpec]
  section_index_by_break_id : Map[@base.NodeId, Int32]
  numpages_page_indices : Map[Int32, Bool]
  mut cached_pages : @sequence.PersistentSeq[PageLayout]
  mut next_page_entry_id : UInt64
  mut cached_total_pages : Int32
  mut cached_block_count : Int32
  mut initialized : Bool
  mut next_task_id : UInt64
  mut in_progress_active : Bool
  mut in_progress_task_id : UInt64
  mut in_progress_doc_identity : UInt64
  mut in_progress_env_identity : UInt64
  mut in_progress_resume_page_index : Int32
  mut in_progress_resume_state : PageContinuationState?
  mut in_progress_working_pages : @sequence.PersistentSeq[PageLayout]
  mut in_progress_stats : PaginationStats?
  mut in_progress_allow_reuse : Bool
  mut in_progress_sorted_dirty : Array[Int32]
  mut in_progress_env_changed : Bool
  mut in_progress_structural_from : Int32?
  mut in_progress_prev_total_pages : Int32
  mut in_progress_numpages_updates : Array[(Int32, Bool)]
  mut in_progress_rebuilt_numpages : Array[(Int32, Int32)]
  mut in_progress_style_keys : Array[(String, Int32, Bool)]
  mut in_progress_style_keys_seen : Map[(String, Int32, Bool), Bool]
  mut in_progress_used_faces : Array[@fonts.FontFaceRef]
  mut in_progress_used_faces_seen : Map[UInt64, Bool]
  mut in_progress_style_deps : Array[StyleDep]
  mut in_progress_env_language : String
  mut in_progress_env_compat_mode : String
  mut in_progress_env_shaping_flags : UInt32
}

///|
pub fn DocxPaginator::new() -> DocxPaginator {
  {
    shape_cache: Map([]),
    block_index: Map([]),
    footnote_map: Map([]),
    footnote_owner: Map([]),
    block_footnote_ids: Map([]),
    float_map: Map([]),
    block_float_ids: Map([]),
    sections: [],
    section_index_by_break_id: Map([]),
    numpages_page_indices: Map([]),
    cached_pages: @sequence.PersistentSeq::empty(),
    next_page_entry_id: 1UL,
    cached_total_pages: 0,
    cached_block_count: 0,
    initialized: false,
    next_task_id: 1UL,
    in_progress_active: false,
    in_progress_task_id: 0UL,
    in_progress_doc_identity: 0UL,
    in_progress_env_identity: 0UL,
    in_progress_resume_page_index: 0,
    in_progress_resume_state: None,
    in_progress_working_pages: @sequence.PersistentSeq::empty(),
    in_progress_stats: None,
    in_progress_allow_reuse: false,
    in_progress_sorted_dirty: [],
    in_progress_env_changed: false,
    in_progress_structural_from: None,
    in_progress_prev_total_pages: 0,
    in_progress_numpages_updates: [],
    in_progress_rebuilt_numpages: [],
    in_progress_style_keys: [],
    in_progress_style_keys_seen: Map([]),
    in_progress_used_faces: [],
    in_progress_used_faces_seen: Map([]),
    in_progress_style_deps: [],
    in_progress_env_language: "",
    in_progress_env_compat_mode: "",
    in_progress_env_shaping_flags: 0U,
  }
}

///|
/// Returns the identity of the currently paused `Incomplete` task, if any.
pub fn DocxPaginator::active_task_identity(
  self : DocxPaginator,
) -> PaginationTaskIdentity? {
  if self.in_progress_active {
    Some({
      task_id: self.in_progress_task_id,
      doc_identity: self.in_progress_doc_identity,
      env_identity: self.in_progress_env_identity,
    })
  } else {
    None
  }
}

///|
fn DocxPaginator::clear_in_progress(self : DocxPaginator) -> Unit {
  self.in_progress_active = false
  self.in_progress_task_id = 0UL
  self.in_progress_doc_identity = 0UL
  self.in_progress_env_identity = 0UL
  self.in_progress_resume_page_index = 0
  self.in_progress_resume_state = None
  self.in_progress_working_pages = @sequence.PersistentSeq::empty()
  self.in_progress_stats = None
  self.in_progress_allow_reuse = false
  self.in_progress_sorted_dirty = []
  self.in_progress_env_changed = false
  self.in_progress_structural_from = None
  self.in_progress_prev_total_pages = 0
  self.in_progress_numpages_updates = []
  self.in_progress_rebuilt_numpages = []
  self.in_progress_style_keys = []
  self.in_progress_style_keys_seen = Map([])
  self.in_progress_used_faces = []
  self.in_progress_used_faces_seen = Map([])
  self.in_progress_style_deps = []
  self.in_progress_env_language = ""
  self.in_progress_env_compat_mode = ""
  self.in_progress_env_shaping_flags = 0U
}

///|
fn DocxPaginator::clear_all(self : DocxPaginator) -> Unit {
  self.shape_cache.clear()
  self.block_index.clear()
  self.footnote_map.clear()
  self.footnote_owner.clear()
  self.block_footnote_ids.clear()
  self.float_map.clear()
  self.block_float_ids.clear()
  self.sections.clear()
  self.section_index_by_break_id.clear()
  self.numpages_page_indices.clear()
  self.cached_pages = @sequence.PersistentSeq::empty()
  self.cached_total_pages = 0
  self.cached_block_count = 0
  self.initialized = false
  self.clear_in_progress()
}

///|
fn DocxPaginator::begin_task(
  self : DocxPaginator,
  env : @fonts.LayoutFontEnv,
  prev_total_pages : Int32,
) -> UInt64 {
  self.clear_in_progress()
  let tid = self.next_task_id
  self.next_task_id += 1UL
  self.in_progress_task_id = tid
  self.in_progress_prev_total_pages = prev_total_pages
  self.in_progress_env_language = env.language
  self.in_progress_env_compat_mode = env.compat_mode
  self.in_progress_env_shaping_flags = env.shaping_flags
  tid
}

///|
fn DocxPaginator::record_in_progress_page_env(
  self : DocxPaginator,
  page : PageLayout,
) -> Unit {
  for dep in page.style_deps {
    let key = (dep.family_hint, dep.weight, dep.italic)
    if !self.in_progress_style_keys_seen.contains(key) {
      self.in_progress_style_keys_seen[key] = true
      self.in_progress_style_keys.push(key)
    }
    self.in_progress_style_deps.push(dep)
  }
  for fref in page.used_faces {
    if fref.face_id != 0UL &&
      !self.in_progress_used_faces_seen.contains(fref.face_id) {
      self.in_progress_used_faces_seen[fref.face_id] = true
      self.in_progress_used_faces.push(fref)
    }
  }
}

///|
fn DocxPaginator::in_progress_deps_valid(
  self : DocxPaginator,
  env : @fonts.LayoutFontEnv,
) -> Bool {
  for dep in self.in_progress_style_deps {
    if !style_dep_valid(
        dep,
        env,
        self.in_progress_env_language,
        self.in_progress_env_compat_mode,
        self.in_progress_env_shaping_flags,
      ) {
      return false
    }
  }
  true
}

///|
fn DocxPaginator::index_block_aux(
  self : DocxPaginator,
  block : LayoutBlock,
) -> Unit {
  let bid = block.id()
  if self.block_footnote_ids.get(bid) is Some(old_fns) {
    for fid in old_fns {
      self.footnote_map.remove(fid)
      self.footnote_owner.remove(fid)
    }
    self.block_footnote_ids.remove(bid)
  }
  if self.block_float_ids.get(bid) is Some(old_fls) {
    for flid in old_fls {
      self.float_map.remove(flid)
    }
    self.block_float_ids.remove(bid)
  }
  match block {
    Paragraph(id~, footnotes~, floats~, ..) => {
      if !footnotes.is_empty() {
        let fids : Array[UInt64] = []
        for fn_def in footnotes {
          self.footnote_map[fn_def.id] = fn_def
          self.footnote_owner[fn_def.id] = id
          fids.push(fn_def.id)
        }
        self.block_footnote_ids[id] = fids
      }
      if !floats.is_empty() {
        let flids : Array[UInt64] = []
        for fl_def in floats {
          self.float_map[fl_def.id] = fl_def
          flids.push(fl_def.id)
        }
        self.block_float_ids[id] = flids
      }
    }
    SectionBreak(id~, spec~, ..) =>
      if self.section_index_by_break_id.get(id) is Some(sec_idx) {
        if sec_idx >= 0 && sec_idx < self.sections.length() {
          self.sections[sec_idx] = spec
        }
      }
    Table(..) => ()
  }
}

///|
fn DocxPaginator::rebuild_indices(
  self : DocxPaginator,
  doc : DocxLayoutDoc,
) -> Unit {
  self.block_index.clear()
  self.footnote_map.clear()
  self.footnote_owner.clear()
  self.block_footnote_ids.clear()
  self.float_map.clear()
  self.block_float_ids.clear()
  self.sections.clear()
  self.section_index_by_break_id.clear()
  self.sections.push(doc.initial_section)
  let entries = doc.blocks.to_array()
  for i in 0..<entries.length() {
    let block = entries[i].payload
    self.block_index[block.id()] = i
    match block {
      SectionBreak(id~, spec~, ..) => {
        let sec_idx = self.sections.length()
        self.sections.push(spec)
        self.section_index_by_break_id[id] = sec_idx
      }
      _ => ()
    }
    self.index_block_aux(block)
  }
  self.cached_block_count = entries.length()
  self.initialized = true
}

///|
fn initial_entry_state(doc : DocxLayoutDoc) -> PageContinuationState {
  {
    block_index: 0,
    intra_offset: 0,
    section_index: 0,
    pending_footnote_ids: [],
    pending_float_ids: [],
    is_even_page: false,
    page_geometry_digest: doc.initial_section.geometry_digest(false),
  }
}

///|
fn DocxPaginator::make_context(
  self : DocxPaginator,
  doc : DocxLayoutDoc,
  env : @fonts.LayoutFontEnv,
  check_env : Bool,
  hint_total_pages : Int32,
) -> BuildContext {
  {
    doc,
    env,
    shape_cache: self.shape_cache,
    footnote_map: self.footnote_map,
    footnote_owner: self.footnote_owner,
    float_map: self.float_map,
    check_env,
    hint_total_pages,
    sections: self.sections,
  }
}

///|
fn DocxPaginator::section_spec_for(
  self : DocxPaginator,
  section_index : Int32,
) -> SectionLayoutSpec {
  if section_index >= 0 && section_index < self.sections.length() {
    self.sections[section_index]
  } else if !self.sections.is_empty() {
    self.sections[0]
  } else {
    SectionLayoutSpec::default()
  }
}

///|
fn DocxPaginator::patch_page_entry_at(
  self : DocxPaginator,
  page_seq : @sequence.PersistentSeq[PageLayout],
  idx : Int32,
  total_pages : Int32,
  env : @fonts.LayoutFontEnv,
) -> (@sequence.PersistentSeq[PageLayout], Bool) raise @base.CoreError {
  guard page_seq.get_by_rank(idx) is Some(entry) else {
    return (page_seq, false)
  }
  let page = entry.payload
  if page.uses_numpages && page.numpages_rendered != total_pages {
    let spec = self.section_spec_for(page.section_index)
    let patched = patch_page_numpages(page, spec, total_pages, env)
    let next_seq = page_seq.update_at(
      idx,
      @sequence.SeqEntry::new(entry.id, entry.rev.next(), 1, patched),
    )
    (next_seq, true)
  } else {
    (page_seq, false)
  }
}

///|
fn DocxPaginator::apply_numpages_patch(
  self : DocxPaginator,
  page_seq : @sequence.PersistentSeq[PageLayout],
  env : @fonts.LayoutFontEnv,
  allow_reuse : Bool,
  prev_total_pages : Int32,
  env_changed : Bool,
) -> (@sequence.PersistentSeq[PageLayout], Int32) raise @base.CoreError {
  let new_total_pages = page_seq.length()
  if !allow_reuse {
    self.numpages_page_indices.clear()
  }
  for upd in self.in_progress_numpages_updates {
    let (idx, uses_np) = upd
    if uses_np && idx >= 0 && idx < new_total_pages {
      self.numpages_page_indices[idx] = true
    } else {
      self.numpages_page_indices.remove(idx)
    }
  }
  if new_total_pages < prev_total_pages {
    for pi in new_total_pages..<prev_total_pages {
      self.numpages_page_indices.remove(pi)
    }
  }
  let mut cur_seq = page_seq
  let mut scanned = 0
  if new_total_pages != prev_total_pages {
    let target_indices : Array[Int32] = []
    for idx, _ in self.numpages_page_indices {
      target_indices.push(idx)
    }
    target_indices.sort()
    for idx in target_indices {
      scanned += 1
      let (next_seq, _) = self.patch_page_entry_at(
        cur_seq, idx, new_total_pages, env,
      )
      cur_seq = next_seq
    }
    return (cur_seq, scanned)
  }
  // Total page count is unchanged: zero full-page scan! Check only newly built pages if needed.
  if env_changed || !self.in_progress_rebuilt_numpages.is_empty() {
    let seen : Map[Int32, Bool] = Map([])
    for item in self.in_progress_rebuilt_numpages {
      let (idx, rendered_total) = item
      if rendered_total != new_total_pages &&
        idx >= 0 &&
        idx < new_total_pages &&
        !seen.contains(idx) {
        seen[idx] = true
        scanned += 1
        let (next_seq, _) = self.patch_page_entry_at(
          cur_seq, idx, new_total_pages, env,
        )
        cur_seq = next_seq
      }
    }
  }
  (cur_seq, scanned)
}

///|
fn sort_unique_ints(values : Array[Int32]) -> Array[Int32] {
  if values.length() <= 1 {
    return values
  }
  values.sort()
  let out : Array[Int32] = [values[0]]
  for i in 1..<values.length() {
    if values[i] != values[i - 1] {
      out.push(values[i])
    }
  }
  out
}

///|
fn sorted_array_contains(sorted : Array[Int32], target : Int32) -> Bool {
  let mut lo = 0
  let mut hi = sorted.length() - 1
  while lo <= hi {
    let mid = lo + (hi - lo) / 2
    let v = sorted[mid]
    if v == target {
      return true
    } else if v < target {
      lo = mid + 1
    } else {
      hi = mid - 1
    }
  }
  false
}

///|
fn has_dirty_in_range(
  sorted_dirty : Array[Int32],
  start_idx : Int32,
  end_idx : Int32,
) -> Bool {
  if sorted_dirty.is_empty() || end_idx < start_idx {
    return false
  }
  let mut lo = 0
  let mut hi = sorted_dirty.length()
  while lo < hi {
    let mid = lo + (hi - lo) / 2
    if sorted_dirty[mid] < start_idx {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  lo < sorted_dirty.length() && sorted_dirty[lo] <= end_idx
}

///|
fn has_dirty_after(sorted_dirty : Array[Int32], end_idx : Int32) -> Bool {
  if sorted_dirty.is_empty() {
    return false
  }
  sorted_dirty[sorted_dirty.length() - 1] > end_idx
}

///|
fn is_done_state(state : PageContinuationState, total_blocks : Int32) -> Bool {
  state.block_index >= total_blocks &&
  state.pending_footnote_ids.is_empty() &&
  state.pending_float_ids.is_empty()
}

///|
fn remaining_blocks_for(
  state : PageContinuationState,
  total_blocks : Int32,
) -> Int32 {
  if state.block_index >= total_blocks {
    0
  } else {
    total_blocks - state.block_index
  }
}

///|
fn budget_active(budget : PaginationBudget) -> Bool {
  budget.max_pages > 0 || budget.max_blocks > 0
}

///|
fn skip_leading_section_breaks(
  doc : DocxLayoutDoc,
  sections : Array[SectionLayoutSpec],
  state : PageContinuationState,
) -> PageContinuationState {
  let mut idx = state.block_index
  let mut sec_idx = state.section_index
  let total = doc.blocks.length()
  while idx < total {
    match doc_block_at(doc, idx) {
      SectionBreak(..) => {
        idx += 1
        sec_idx += 1
      }
      _ => break
    }
  }
  if idx == state.block_index {
    return state
  }
  let spec = if sec_idx >= 0 && sec_idx < sections.length() {
    sections[sec_idx]
  } else {
    doc.initial_section
  }
  {
    ..state,
    block_index: idx,
    intra_offset: 0,
    section_index: sec_idx,
    page_geometry_digest: spec.geometry_digest(state.is_even_page),
  }
}

///|
fn page_is_dirty(
  doc : DocxLayoutDoc,
  page : PageLayout,
  sorted_dirty : Array[Int32],
  structural_from : Int32?,
) -> Bool {
  if structural_from is Some(sf) && page.block_end_idx >= sf {
    return true
  }
  if has_dirty_in_range(sorted_dirty, page.block_start_idx, page.block_end_idx) {
    return true
  }
  // A keep_next paragraph at the end of a page depends on the next block's height.
  if page.block_end_idx >= 0 && page.block_end_idx < doc.blocks.length() {
    match doc_block_at(doc, page.block_end_idx) {
      Paragraph(keep_next=true, ..) => {
        let next_idx = page.block_end_idx + 1
        if (structural_from is Some(sf) && next_idx >= sf) ||
          sorted_array_contains(sorted_dirty, next_idx) {
          return true
        }
      }
      _ => ()
    }
  }
  false
}

///|
fn DocxPaginator::write_page_at(
  self : DocxPaginator,
  page_seq : @sequence.PersistentSeq[PageLayout],
  index : Int32,
  page : PageLayout,
) -> @sequence.PersistentSeq[PageLayout] raise @base.CoreError {
  if index < page_seq.length() {
    match page_seq.get_by_rank(index) {
      Some(existing) =>
        page_seq.update_at(
          index,
          @sequence.SeqEntry::new(existing.id, existing.rev.next(), 1, page),
        )
      None => abort("unreachable page rank")
    }
  } else {
    let eid = self.next_page_entry_id
    self.next_page_entry_id += 1UL
    page_seq.insert_at(
      index,
      @sequence.SeqEntry::new(
        @base.NodeId::new(eid),
        @base.NodeRev::new(1UL),
        1,
        page,
      ),
    )
  }
}

///|
fn DocxPaginator::run_loop(
  self : DocxPaginator,
  doc : DocxLayoutDoc,
  env : @fonts.LayoutFontEnv,
  start_page_index : Int32,
  start_state : PageContinuationState,
  initial_page_seq : @sequence.PersistentSeq[PageLayout],
  allow_reuse : Bool,
  sorted_dirty : Array[Int32],
  env_changed : Bool,
  structural_from : Int32?,
  budget : PaginationBudget,
  initial_visited : Int32,
  initial_reshaped : Int32,
  initial_relayed : Int32,
  initial_reused : Int32,
  initial_stopped : Int32,
  initial_cascade : Int32,
  full_summary_rebuilds : Int32,
) -> PaginationOutput raise @base.CoreError {
  let total_blocks = doc.blocks.length()
  let has_budget = budget_active(budget)
  let prev_total_pages = self.in_progress_prev_total_pages
  let ctx = self.make_context(doc, env, env_changed, prev_total_pages)
  let mut page_seq = initial_page_seq
  let mut pi = start_page_index
  let mut cur_state = if pi == 0 {
    skip_leading_section_breaks(doc, self.sections, start_state)
  } else {
    start_state
  }
  let mut visited_blocks = initial_visited
  let mut reshaped_paragraphs = initial_reshaped
  let mut relayed_pages = initial_relayed
  let mut reused_pages = initial_reused
  let mut stopped_at_page = initial_stopped
  let mut cascade_pages = initial_cascade
  let mut pages_this_call = 0
  let mut visited_this_call = 0
  let cached_len = self.cached_pages.length()
  while !is_done_state(cur_state, total_blocks) {
    if (budget.max_pages > 0 && pages_this_call >= budget.max_pages) ||
      (budget.max_blocks > 0 && visited_this_call >= budget.max_blocks) {
      let doc_identity = compute_doc_identity(doc)
      let env_identity = compute_env_identity(
        env,
        self.in_progress_style_keys,
        self.in_progress_used_faces,
      )
      let task_identity : PaginationTaskIdentity = {
        task_id: self.in_progress_task_id,
        doc_identity,
        env_identity,
      }
      let status = Incomplete(
        task_identity~,
        resume_page_index=pi,
        resume_state=cur_state,
        remaining_blocks=remaining_blocks_for(cur_state, total_blocks),
      )
      self.in_progress_active = true
      self.in_progress_doc_identity = doc_identity
      self.in_progress_env_identity = env_identity
      self.in_progress_resume_page_index = pi
      self.in_progress_resume_state = Some(cur_state)
      self.in_progress_working_pages = page_seq
      self.in_progress_allow_reuse = allow_reuse
      self.in_progress_sorted_dirty = sorted_dirty
      self.in_progress_env_changed = env_changed
      self.in_progress_structural_from = structural_from
      let out_seq = if pi < page_seq.length() {
        let (prefix_seq, _) = page_seq.delete_range(pi, page_seq.length() - pi)
        prefix_seq
      } else {
        page_seq
      }
      let stats : PaginationStats = {
        total_pages: pi,
        visited_blocks,
        reshaped_paragraphs,
        relayed_pages,
        reused_pages,
        copied_page_entries: 0,
        numpages_scanned_pages: 0,
        identity_hashed_blocks: 0,
        stopped_at_page,
        cascade_pages,
        full_summary_rebuilds,
        status,
      }
      self.in_progress_stats = Some(stats)
      return { page_seq: out_seq, stats, }
    }
    let page_num = pi + 1
    if allow_reuse && pi < cached_len {
      let cp = self.cached_pages.get_by_rank(pi).unwrap().payload
      let dirty = page_is_dirty(doc, cp, sorted_dirty, structural_from)
      let env_ok = !env_changed || page_env_valid(cp, env)
      if cp.page_number == page_num &&
        cp.entry_state == cur_state &&
        !dirty &&
        env_ok {
        // Fast-forward the clean suffix in O(log P) via structural sharing — zero page copying!
        if !has_budget &&
          !env_changed &&
          structural_from is None &&
          !has_dirty_after(sorted_dirty, cp.block_end_idx) {
          let total_len = page_seq.length()
          reused_pages += total_len - pi
          if page_seq.get_by_rank(total_len - 1) is Some(last_entry) {
            cur_state = last_entry.payload.exit_state
          }
          pi = total_len
          break
        }
        if has_budget {
          self.record_in_progress_page_env(cp)
        }
        reused_pages += 1
        pages_this_call += 1
        cur_state = cp.exit_state
        pi += 1
        continue
      }
      if !dirty {
        cascade_pages += 1
      }
    }
    let (built, vis, resh) = build_single_page(ctx, page_num, cur_state)
    page_seq = self.write_page_at(page_seq, pi, built)
    self.in_progress_numpages_updates.push((pi, built.uses_numpages))
    if built.uses_numpages {
      self.in_progress_rebuilt_numpages.push((pi, built.numpages_rendered))
    }
    if has_budget {
      self.record_in_progress_page_env(built)
    }
    visited_blocks += vis
    visited_this_call += vis
    reshaped_paragraphs += resh
    relayed_pages += 1
    stopped_at_page = page_num
    pages_this_call += 1
    cur_state = built.exit_state
    pi += 1
  }
  if pi < page_seq.length() {
    let (trimmed, _) = page_seq.delete_range(pi, page_seq.length() - pi)
    page_seq = trimmed
  }
  let (patched_seq, numpages_scanned_pages) = self.apply_numpages_patch(
    page_seq, env, allow_reuse, prev_total_pages, env_changed,
  )
  self.cached_pages = patched_seq
  self.cached_total_pages = patched_seq.length()
  self.clear_in_progress()
  let stats : PaginationStats = {
    total_pages: patched_seq.length(),
    visited_blocks,
    reshaped_paragraphs,
    relayed_pages,
    reused_pages,
    copied_page_entries: 0,
    numpages_scanned_pages,
    identity_hashed_blocks: 0,
    stopped_at_page,
    cascade_pages,
    full_summary_rebuilds,
    status: Complete,
  }
  { page_seq: patched_seq, stats, }
}

///|
/// Clears all caches and performs full cold layout from scratch.
pub fn DocxPaginator::paginate_cold(
  self : DocxPaginator,
  doc : DocxLayoutDoc,
  env : @fonts.LayoutFontEnv,
  budget~ : PaginationBudget = PaginationBudget::unlimited(),
) -> PaginationOutput raise @base.CoreError {
  self.clear_all()
  self.rebuild_indices(doc)
  ignore(self.begin_task(env, 0))
  self.run_loop(
    doc,
    env,
    0,
    initial_entry_state(doc),
    @sequence.PersistentSeq::empty(),
    false,
    [],
    false,
    None,
    budget,
    0,
    0,
    0,
    0,
    0,
    0,
    1,
  )
}

///|
/// Incrementally re-paginates `doc` using `dirty_hint`, reusing every valid clean page.
pub fn DocxPaginator::paginate_incremental(
  self : DocxPaginator,
  doc : DocxLayoutDoc,
  env : @fonts.LayoutFontEnv,
  dirty_hint : DirtyHint,
  budget~ : PaginationBudget = PaginationBudget::unlimited(),
) -> PaginationOutput raise @base.CoreError {
  let mut full_summary_rebuilds = 0
  let mut structural_from = dirty_hint.structural_change_from
  if !self.initialized || doc.blocks.length() != self.cached_block_count {
    self.rebuild_indices(doc)
    full_summary_rebuilds = 1
    structural_from = Some(0)
  } else if structural_from is Some(_) {
    self.rebuild_indices(doc)
    full_summary_rebuilds = 1
  } else if !self.sections.is_empty() && self.sections[0] != doc.initial_section {
    self.sections[0] = doc.initial_section
    structural_from = Some(0)
  }
  let raw_dirty : Array[Int32] = []
  for id in dirty_hint.dirty_block_ids {
    match self.block_index.get(id) {
      Some(idx) => {
        raw_dirty.push(idx)
        if idx >= 0 && idx < doc.blocks.length() {
          self.index_block_aux(doc_block_at(doc, idx))
        }
      }
      None => {
        self.rebuild_indices(doc)
        full_summary_rebuilds += 1
        structural_from = Some(0)
        break
      }
    }
  }
  let sorted_dirty = sort_unique_ints(raw_dirty)
  // Fast-path when doc is already empty.
  if doc.blocks.is_empty() {
    self.clear_in_progress()
    self.numpages_page_indices.clear()
    self.cached_pages = @sequence.PersistentSeq::empty()
    self.cached_total_pages = 0
    return {
      page_seq: @sequence.PersistentSeq::empty(),
      stats: {
        total_pages: 0,
        visited_blocks: 0,
        reshaped_paragraphs: 0,
        relayed_pages: 0,
        reused_pages: 0,
        copied_page_entries: 0,
        numpages_scanned_pages: 0,
        identity_hashed_blocks: 0,
        stopped_at_page: 0,
        cascade_pages: 0,
        full_summary_rebuilds,
        status: Complete,
      },
    }
  }
  let allow_reuse = self.cached_pages.length() > 0 && structural_from != Some(0)
  let prev_total_pages = if allow_reuse { self.cached_total_pages } else { 0 }
  ignore(self.begin_task(env, prev_total_pages))
  let initial_seq = if allow_reuse {
    self.cached_pages
  } else {
    @sequence.PersistentSeq::empty()
  }
  self.run_loop(
    doc,
    env,
    0,
    initial_entry_state(doc),
    initial_seq,
    allow_reuse,
    sorted_dirty,
    dirty_hint.env_changed,
    structural_from,
    budget,
    0,
    0,
    0,
    0,
    0,
    0,
    full_summary_rebuilds,
  )
}

///|
/// Resumes an `Incomplete` pagination pass after verifying task, document,
/// font-environment, page-index, and continuation-state identity.
///
/// Clears stale in-progress state and raises `@base.InvalidTarget` on any mismatch
/// so pages from different document revisions or font environments are never mixed.
pub fn DocxPaginator::resume_pagination(
  self : DocxPaginator,
  doc : DocxLayoutDoc,
  env : @fonts.LayoutFontEnv,
  resume_page_index : Int32,
  resume_state : PageContinuationState,
  budget~ : PaginationBudget = PaginationBudget::unlimited(),
  task_id~ : UInt64? = None,
) -> PaginationOutput raise @base.CoreError {
  guard self.in_progress_active else {
    raise @base.InvalidTarget(
      reason="pagination_resume_mismatch: no active incomplete pagination task",
    )
  }
  if task_id is Some(expected_tid) && expected_tid != self.in_progress_task_id {
    let actual_tid = self.in_progress_task_id
    self.clear_in_progress()
    raise @base.InvalidTarget(
      reason="pagination_resume_mismatch: task_id mismatch (expected \{actual_tid}, got \{expected_tid})",
    )
  }
  if resume_page_index != self.in_progress_resume_page_index ||
    Some(resume_state) != self.in_progress_resume_state {
    let expected_pi = self.in_progress_resume_page_index
    self.clear_in_progress()
    raise @base.InvalidTarget(
      reason="pagination_resume_mismatch: continuation state or page index mismatch (expected page \{expected_pi}, got \{resume_page_index})",
    )
  }
  let cur_doc_identity = compute_doc_identity(doc)
  if cur_doc_identity != self.in_progress_doc_identity {
    let expected_doc = self.in_progress_doc_identity
    self.clear_in_progress()
    raise @base.InvalidTarget(
      reason="pagination_resume_mismatch: document identity changed (expected \{expected_doc}, got \{cur_doc_identity})",
    )
  }
  let cur_env_identity = compute_env_identity(
    env,
    self.in_progress_style_keys,
    self.in_progress_used_faces,
  )
  if cur_env_identity != self.in_progress_env_identity ||
    !self.in_progress_deps_valid(env) {
    let expected_env = self.in_progress_env_identity
    self.clear_in_progress()
    raise @base.InvalidTarget(
      reason="pagination_resume_mismatch: font environment identity changed (expected \{expected_env}, got \{cur_env_identity})",
    )
  }
  let prev = match self.in_progress_stats {
    Some(s) => s
    None => {
      self.clear_in_progress()
      raise @base.InvalidTarget(
        reason="pagination_resume_mismatch: missing in-progress stats",
      )
    }
  }
  self.run_loop(
    doc,
    env,
    resume_page_index,
    resume_state,
    self.in_progress_working_pages,
    self.in_progress_allow_reuse,
    self.in_progress_sorted_dirty,
    self.in_progress_env_changed,
    self.in_progress_structural_from,
    budget,
    prev.visited_blocks,
    prev.reshaped_paragraphs,
    prev.relayed_pages,
    prev.reused_pages,
    prev.stopped_at_page,
    prev.cascade_pages,
    prev.full_summary_rebuilds,
  )
}
