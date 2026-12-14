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
  let mut prefix = 0
  let mut suffix = 0
  let positions : Array[PagePosition] = []
  // Single-column paragraph layout writes only to the current frame.
  let share_frames = cache.share_geometry &&
    self.columns.count == 1 &&
    flow.tables.is_empty()
  if previous is Some(old) && keys is Some(current) {
    while prefix < old.keys.length().min(current.length()) &&
          old.keys[prefix] == current[prefix] {
      prefix += 1
    }
    if prefix == old.keys.length() && prefix == current.length() {
      self.restore(
        old,
        old.positions.last().unwrap(),
        images,
        cache.share_geometry,
        share_frames,
      )
      for index, block in blocks {
        self.retain_block(
          block,
          old.positions[index],
          old.positions[index + 1],
          cache,
          probe,
          profile,
        )
      }
      return (0, self.pages.length(), Some(old))
    }
    while suffix < old.keys.length().min(current.length()) - prefix &&
          old.keys[old.keys.length() - suffix - 1] ==
          current[current.length() - suffix - 1] {
      suffix += 1
    }
    self.restore(
      old,
      old.positions[prefix],
      images,
      cache.share_geometry,
      share_frames,
    )
    positions.append(old.positions[0:prefix + 1].to_owned())
    for index in 0..<prefix {
      self.retain_block(
        blocks[index],
        old.positions[index],
        old.positions[index + 1],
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
  let mut index = prefix
  while index < blocks.length() {
    if previous is Some(old) &&
      keys is Some(current) &&
      index > prefix &&
      index >= current.length() - suffix {
      let old_index = old.keys.length() - (current.length() - index)
      let before = old.positions[old_index]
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
        self.append_tail(
          old,
          before,
          images,
          cache.share_geometry,
          share_frames,
        )
        for next in (old_index + 1)..<old.positions.length() {
          positions.push(translated_position(old.positions[next], before, now))
        }
        for next in index..<blocks.length() {
          self.retain_block(
            blocks[next],
            positions[next],
            positions[next + 1],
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
  let next = if keys is Some(keys) {
    PaginationCache::capture(
      context,
      keys,
      positions,
      self.pages,
      self.anchorPlacements,
      previous.map(old => { old, prefix: prefix_pages, tail, }),
      cache.share_geometry,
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
