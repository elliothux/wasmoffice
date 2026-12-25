///|
fn Pagination::body(
  self : Pagination,
  probe : TextProbe,
  flow : Flow,
  cache : ParagraphCache,
  profile : Map[String, String],
  images : Images,
  previous : PaginationCache?,
) -> (Int32, Int32, PaginationCache?) raise @failure.Failure {
  let blocks = flow.body_blocks()
  // Note reservations must be replayed with their reference lines.
  let keys = if self.continuation is None &&
    flow.notes.is_empty() &&
    self.notePending.is_empty() {
    pagination_keys(blocks, cache)
  } else {
    None
  }
  let context = Json::array([
    self.page.to_json(),
    self.anchorPage.to_json(),
    Json::array(self.setups.map(page => page.to_json())),
    Json::array(self.pageSetups.map(page => page.to_json())),
    Json(flow.additiveSpacing),
    Json(self.columns),
    Json(self.avoidAnchorOverlap),
    Json(self.wrapping),
    self.balance
    .map(value => Json::array([Json(value.0), Json(value.1)]))
    .unwrap_or(Json::null()),
    Json(cache.profile.source),
  ]).stringify()
  let previous = match previous {
    Some(old) if old.context == context && keys is Some(_) => Some(old)
    _ => None
  }
  self.comparedBlocks = 0
  self.translatedPositions = 0
  let mut prefix = 0
  let mut suffix = 0
  let mut compared_blocks = 0
  let mut translated_positions = 0
  let positions : Array[PagePosition] = []
  // Single-column paragraph layout writes only to the current frame.
  let share_frames = cache.share_geometry &&
    self.columns.count == 1 &&
    flow.tables.is_empty()
  if previous is Some(old) && keys is Some(current) {
    if old.blockIndex is Some(old_index) {
      let current_index = BlockIndex::from_keys(
        blocks[:],
        current[:],
        old_index.max_generation() + 1,
      )
      let (matched_prefix, prefix_cmp) = old_index.find_common_prefix(
        current_index,
      )
      prefix = matched_prefix
      compared_blocks += prefix_cmp
      if prefix == old.keys.length() && prefix == current.length() {
        let (end_pos, end_t) = old.last_position()
        translated_positions += end_t
        self.restore(old, end_pos, images, cache.share_geometry, share_frames)
        for index, block in blocks {
          self.retain_block(
            block,
            old.retain_position(index, 0),
            old.retain_position(index + 1, 0),
            cache,
            probe,
            profile,
          )
        }
        self.comparedBlocks = compared_blocks
        self.translatedPositions = translated_positions
        return (0, self.pages.length(), Some(old))
      }
      let (matched_suffix, suffix_cmp) = old_index.find_common_suffix(
        current_index, prefix,
      )
      suffix = matched_suffix
      compared_blocks += suffix_cmp
    } else {
      while prefix < old.keys.length().min(current.length()) {
        compared_blocks += 1
        if old.keys[prefix] == current[prefix] {
          prefix += 1
        } else {
          break
        }
      }
      if prefix == old.keys.length() && prefix == current.length() {
        let (end_pos, end_t) = old.last_position()
        translated_positions += end_t
        self.restore(old, end_pos, images, cache.share_geometry, share_frames)
        for index, block in blocks {
          self.retain_block(
            block,
            old.retain_position(index, 0),
            old.retain_position(index + 1, 0),
            cache,
            probe,
            profile,
          )
        }
        self.comparedBlocks = compared_blocks
        self.translatedPositions = translated_positions
        return (0, self.pages.length(), Some(old))
      }
      while suffix < old.keys.length().min(current.length()) - prefix {
        compared_blocks += 1
        if old.keys[old.keys.length() - suffix - 1] ==
          current[current.length() - suffix - 1] {
          suffix += 1
        } else {
          break
        }
      }
    }
    let (prefix_pos, prefix_t) = old.position_at(prefix)
    translated_positions += prefix_t
    self.restore(old, prefix_pos, images, cache.share_geometry, share_frames)
    if old.tail_shift is Some(shift) && prefix + 1 > shift.start {
      positions.append(old.positions[0:shift.start].to_owned())
      for k in shift.start..<=prefix {
        let (pos, t) = old.position_at(k)
        positions.push(pos)
        translated_positions += t
      }
    } else {
      positions.append(old.positions[0:prefix + 1].to_owned())
    }
    for index in 0..<prefix {
      self.retain_block(
        blocks[index],
        positions[index],
        positions[index + 1],
        cache,
        probe,
        profile,
      )
    }
  } else if keys is Some(_) {
    positions.push(self.position())
  }
  let prefix_pages = self.pages.length() - 1
  let mut reused = prefix_pages
  let mut reflowed = 1
  let mut tail = None
  let mut tail_shift : TailPositionShift? = None
  let mut tail_reuse : (Int32, Int32, Int32, Int32, Bool)? = None
  let mut index = prefix
  while index < blocks.length() {
    if previous is Some(old) &&
      keys is Some(current) &&
      index > prefix &&
      index >= current.length() - suffix {
      let old_pos_index = old.keys.length() - (current.length() - index)
      let (before, before_t) = old.position_at(old_pos_index)
      translated_positions += before_t
      let now = self.position()
      if now.stable(before) &&
        (
          !self.avoidAnchorOverlap ||
          (
            now.page == before.page &&
            now.anchors == before.anchors &&
            (for i, placement in self.anchorPlacements {
              if !placement.same_state(old.anchors[i]) {
                break false
              }
            } nobreak {
              true
            })
          )
        ) &&
        (self.pageSetups.is_empty() || now.page == before.page) &&
        self.page_at(now.page).same_setup(self.page_at(before.page)) &&
        (
          (now.page / self.columns.count - before.page / self.columns.count) % 2 ==
          0 ||
          self.setups.is_empty() ||
          self.setups[1].same_setup(self.setups[2])
        ) {
        reflowed = now.page - prefix_pages + 1
        reused += old.pages.length() - before.page - 1
        tail = Some((now.page + 1, before.page + 1))
        self.translatedPositions = translated_positions
        self.append_tail(
          old,
          before,
          images,
          cache.share_geometry,
          share_frames,
        )
        translated_positions = self.translatedPositions
        let (next_shift, shift_t) = build_tail_shift(
          old,
          old_pos_index,
          index + 1,
          before,
          now,
        )
        tail_shift = next_shift
        translated_positions += shift_t
        let page_delta = now.page - before.page
        let count_delta = now.count - before.count
        tail_reuse = Some(
          (index, old_pos_index, page_delta, count_delta, shift_t > 0),
        )
        for next in index..<blocks.length() {
          self.retain_block(
            blocks[next],
            old.retain_position(old_pos_index + (next - index), page_delta),
            old.retain_position(old_pos_index + (next - index) + 1, page_delta),
            cache,
            probe,
            profile,
          )
        }
        index = blocks.length()
        break
      }
    }
    blocks[index].place(
      self,
      cache,
      probe,
      profile,
      images,
      flow.additiveSpacing,
    )
    index += 1
    if keys is Some(_) {
      positions.push(self.position())
    }
    reflowed = self.pages.length() - prefix_pages
  }
  self.comparedBlocks = compared_blocks
  self.translatedPositions = translated_positions
  let next = if keys is Some(keys) {
    let block_index = Some(
      BlockIndex::rebuild_with_reuse(
        previous.bind(old => old.blockIndex),
        blocks,
        keys,
        prefix,
        positions,
        self.pages,
        tail_reuse,
      ),
    )
    PaginationCache::capture(
      context,
      keys,
      positions,
      self.pages,
      self.anchorPlacements,
      previous.map(old => { old, prefix: prefix_pages, tail, }),
      cache.share_geometry,
      block_index,
      tail_shift,
    )
  } else {
    None
  }
  (reflowed, reused, next)
}

///|
fn PageSetup::same_setup(self : PageSetup, other : PageSetup) -> Bool {
  physical_equal(self, other) || self.to_json() == other.to_json()
}
