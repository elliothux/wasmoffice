///|
/// Clean-prefix binary search and page-dirtiness helpers for `DocxPaginator`.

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
fn page_ends_with_keep_next(doc : DocxLayoutDoc, page : PageLayout) -> Bool {
  if page.block_end_idx >= 0 && page.block_end_idx < doc.blocks.length() {
    match doc_block_at(doc, page.block_end_idx) {
      Paragraph(keep_next=true, ..) => true
      _ => false
    }
  } else {
    false
  }
}

///|
fn page_ends_with_section_break(doc : DocxLayoutDoc, page : PageLayout) -> Bool {
  if page.block_end_idx >= 0 && page.block_end_idx < doc.blocks.length() {
    match doc_block_at(doc, page.block_end_idx) {
      SectionBreak(..) => true
      _ => false
    }
  } else {
    false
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
  // Any page that did not terminate at a hard SectionBreak may have stopped
  // because `next_idx` did not fit (keep_lines, keep_next, spacing, height,
  // table row, or footnote/float); re-evaluate it so shrinking `next_idx`
  // can pull back onto this page.
  if !page_ends_with_section_break(doc, page) {
    let next_idx = page.block_end_idx + 1
    if (structural_from is Some(sf) && next_idx >= sf) ||
      sorted_array_contains(sorted_dirty, next_idx) {
      return true
    }
  }
  false
}

///|
/// Finds the first cached page index that may be affected by `sorted_dirty[0]`
/// in O(log P) cached-page probes, plus safety step-back for cross-page
/// continuations, carried footnotes/floats, and `keep_next` predecessors.
///
/// Returns `(start_pi, start_state, probes)`.
fn find_clean_prefix_skip(
  doc : DocxLayoutDoc,
  cached_pages : @sequence.PersistentSeq[PageLayout],
  sorted_dirty : Array[Int32],
  default_start_state : PageContinuationState,
) -> (Int32, PageContinuationState, Int32) {
  let cached_len = cached_pages.length()
  if cached_len <= 0 || sorted_dirty.is_empty() {
    return (0, default_start_state, 0)
  }
  let first_dirty = sorted_dirty[0]
  let mut probes = 0
  let mut lo = 0
  let mut hi = cached_len
  while lo < hi {
    let mid = lo + (hi - lo) / 2
    probes += 1
    let cp = cached_pages.get_by_rank(mid).unwrap().payload
    if cp.block_end_idx >= first_dirty {
      hi = mid
    } else {
      lo = mid + 1
    }
  }
  // Safety step-back: never skip a predecessor page that carries state into
  // `lo`, continues a block onto `lo`, stopped at the lookahead boundary
  // before `first_dirty` (pull-back reflow), or ends with `keep_next`.
  let mut prev_exit_state : PageContinuationState? = None
  while lo > 0 {
    probes += 1
    let prev = cached_pages.get_by_rank(lo - 1).unwrap().payload
    let must_step_back = prev.block_end_idx >= first_dirty ||
      (
        !page_ends_with_section_break(doc, prev) &&
        prev.block_end_idx + 1 == first_dirty
      ) ||
      !prev.exit_state.pending_footnote_ids.is_empty() ||
      !prev.exit_state.pending_float_ids.is_empty() ||
      (
        prev.exit_state.intra_offset > 0 &&
        prev.exit_state.block_index >= first_dirty
      ) ||
      page_ends_with_keep_next(doc, prev)
    if must_step_back {
      lo -= 1
      prev_exit_state = None
    } else {
      prev_exit_state = Some(prev.exit_state)
      break
    }
  }
  let start_state = match prev_exit_state {
    Some(st) => st
    None => default_start_state
  }
  (lo, start_state, probes)
}
