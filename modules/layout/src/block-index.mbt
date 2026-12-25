///|
const BlockFnvOffset : UInt64 = 14695981039346656037UL

///|
const BlockFnvOffset2 : UInt64 = 11400714819323198485UL

///|
const BlockFnvPrime : UInt64 = 1099511628211UL

///|
const BlockDigestBase1 : UInt64 = 15485907386658061715UL

///|
const BlockDigestBase2 : UInt64 = 11400714819323198485UL

///|
const BlockSplitMix1 : UInt64 = 13787848793156543929UL

///|
const BlockSplitMix2 : UInt64 = 10723151780598845931UL

///|
const BlockIndexNodeUnits : Int32 = 12

///|
priv enum BlockNodeKind {
  Leaf(String)
  Branch(BlockNode, BlockNode)
}

///|
priv struct BlockNode {
  kind : BlockNodeKind
  height : Int32
  blockCount : Int32
  nodeCount : Int32
  keyUnits : Int32
  utf16Length : Int32
  sourceStart : Int32
  sourceEnd : Int32
  layoutGeneration : Int32
  reusableHeight : Double
  contentHash : UInt64
  verifyHash : UInt64
  genHash : UInt64
  hashPow : UInt64
  verifyPow : UInt64
  lazyPageDelta : Int32
  lazyCountDelta : Int32
  lazySourceDelta : Int32
}

///|
priv struct BlockDigest {
  blockCount : Int32
  utf16Length : Int32
  keyUnits : Int32
  contentHash : UInt64
  verifyHash : UInt64
  genHash : UInt64
  hashPow : UInt64
  verifyPow : UInt64
}

///|
priv enum PrefixStep {
  AllMatched
  Mismatch
  Misaligned
}

///|
priv struct BlockIndex {
  root : BlockNode?
}

///|
fn block_key_hashes(key : String) -> (UInt64, UInt64) {
  let mut h1 = BlockFnvOffset
  let mut h2 = BlockFnvOffset2
  let len = key.length().to_int64().reinterpret_as_uint64()
  h1 = (h1 ^ len) * BlockFnvPrime
  h2 = (h2 ^ len) * BlockDigestBase2
  for i in 0..<key.length() {
    let unit = key.code_unit_at(i).to_int().to_int64().reinterpret_as_uint64()
    h1 = (h1 ^ unit) * BlockFnvPrime
    h2 = (h2 ^ unit) * BlockDigestBase2
  }
  ((h1 ^ len) * BlockSplitMix1 + 1UL, (h2 ^ len) * BlockSplitMix2 + 1UL)
}

///|
fn block_generation_hash(generation : Int32) -> UInt64 {
  (BlockFnvOffset ^ generation.to_int64().reinterpret_as_uint64()) *
  BlockFnvPrime +
  1UL
}

///|
fn BlockDigest::empty() -> BlockDigest {
  {
    blockCount: 0,
    utf16Length: 0,
    keyUnits: 0,
    contentHash: 0UL,
    verifyHash: 0UL,
    genHash: 0UL,
    hashPow: 1UL,
    verifyPow: 1UL,
  }
}

///|
fn BlockDigest::matches(
  self : BlockDigest,
  other : BlockDigest,
  require_gen : Bool,
) -> Bool {
  self.blockCount == other.blockCount &&
  self.utf16Length == other.utf16Length &&
  self.keyUnits == other.keyUnits &&
  self.contentHash == other.contentHash &&
  self.verifyHash == other.verifyHash &&
  (!require_gen || self.genHash == other.genHash)
}

///|
fn combine_digest(left : BlockDigest, right : BlockDigest) -> BlockDigest {
  if left.blockCount == 0 {
    return right
  }
  if right.blockCount == 0 {
    return left
  }
  {
    blockCount: left.blockCount + right.blockCount,
    utf16Length: left.utf16Length + right.utf16Length,
    keyUnits: left.keyUnits + right.keyUnits,
    contentHash: left.contentHash * right.hashPow + right.contentHash,
    verifyHash: left.verifyHash * right.verifyPow + right.verifyHash,
    genHash: left.genHash * right.hashPow + right.genHash,
    hashPow: left.hashPow * right.hashPow,
    verifyPow: left.verifyPow * right.verifyPow,
  }
}

///|
fn BlockNode::leaf(
  key : String,
  utf16Length : Int32,
  sourceStart : Int32,
  sourceEnd : Int32,
  layoutGeneration : Int32,
  reusableHeight : Double,
) -> BlockNode {
  let (contentHash, verifyHash) = block_key_hashes(key)
  {
    kind: Leaf(key),
    height: 1,
    blockCount: 1,
    nodeCount: 1,
    keyUnits: key.length(),
    utf16Length,
    sourceStart,
    sourceEnd,
    layoutGeneration,
    reusableHeight,
    contentHash,
    verifyHash,
    genHash: block_generation_hash(layoutGeneration),
    hashPow: BlockDigestBase1,
    verifyPow: BlockDigestBase2,
    lazyPageDelta: 0,
    lazyCountDelta: 0,
    lazySourceDelta: 0,
  }
}

///|
fn BlockNode::digest(self : BlockNode) -> BlockDigest {
  {
    blockCount: self.blockCount,
    utf16Length: self.utf16Length,
    keyUnits: self.keyUnits,
    contentHash: self.contentHash,
    verifyHash: self.verifyHash,
    genHash: self.genHash,
    hashPow: self.hashPow,
    verifyPow: self.verifyPow,
  }
}

///|
fn BlockNode::with_deltas(
  self : BlockNode,
  page_delta : Int32,
  count_delta : Int32,
  source_delta : Int32,
) -> BlockNode {
  if page_delta == 0 && count_delta == 0 && source_delta == 0 {
    return self
  }
  {
    ..self,
    sourceStart: self.sourceStart + source_delta,
    sourceEnd: self.sourceEnd + source_delta,
    lazyPageDelta: self.lazyPageDelta + page_delta,
    lazyCountDelta: self.lazyCountDelta + count_delta,
    lazySourceDelta: self.lazySourceDelta + source_delta,
  }
}

///|
fn BlockNode::children(self : BlockNode) -> (BlockNode, BlockNode)? {
  match self.kind {
    Leaf(_) => None
    Branch(left, right) =>
      Some(
        (
          left.with_deltas(
            self.lazyPageDelta,
            self.lazyCountDelta,
            self.lazySourceDelta,
          ),
          right.with_deltas(
            self.lazyPageDelta,
            self.lazyCountDelta,
            self.lazySourceDelta,
          ),
        ),
      )
  }
}

///|
fn make_branch(left : BlockNode, right : BlockNode) -> BlockNode {
  {
    kind: Branch(left, right),
    height: 1 + left.height.max(right.height),
    blockCount: left.blockCount + right.blockCount,
    nodeCount: 1 + left.nodeCount + right.nodeCount,
    keyUnits: left.keyUnits + right.keyUnits,
    utf16Length: left.utf16Length + right.utf16Length,
    sourceStart: left.sourceStart.min(right.sourceStart),
    sourceEnd: left.sourceEnd.max(right.sourceEnd),
    layoutGeneration: left.layoutGeneration.max(right.layoutGeneration),
    reusableHeight: left.reusableHeight + right.reusableHeight,
    contentHash: left.contentHash * right.hashPow + right.contentHash,
    verifyHash: left.verifyHash * right.verifyPow + right.verifyHash,
    genHash: left.genHash * right.hashPow + right.genHash,
    hashPow: left.hashPow * right.hashPow,
    verifyPow: left.verifyPow * right.verifyPow,
    lazyPageDelta: 0,
    lazyCountDelta: 0,
    lazySourceDelta: 0,
  }
}

///|
fn rebalance_branch(left : BlockNode, right : BlockNode) -> BlockNode {
  if right.height > left.height + 1 {
    let (rl, rr) = right.children().unwrap()
    if rl.height > rr.height {
      let (rll, rlr) = rl.children().unwrap()
      make_branch(make_branch(left, rll), make_branch(rlr, rr))
    } else {
      make_branch(make_branch(left, rl), rr)
    }
  } else if left.height > right.height + 1 {
    let (ll, lr) = left.children().unwrap()
    if lr.height > ll.height {
      let (lrl, lrr) = lr.children().unwrap()
      make_branch(make_branch(ll, lrl), make_branch(lrr, right))
    } else {
      make_branch(ll, make_branch(lr, right))
    }
  } else {
    make_branch(left, right)
  }
}

///|
fn join_nodes(left : BlockNode, right : BlockNode) -> BlockNode {
  if left.height > right.height + 1 {
    let (ll, lr) = left.children().unwrap()
    rebalance_branch(ll, join_nodes(lr, right))
  } else if right.height > left.height + 1 {
    let (rl, rr) = right.children().unwrap()
    rebalance_branch(join_nodes(left, rl), rr)
  } else {
    make_branch(left, right)
  }
}

///|
fn join_opt(left : BlockNode?, right : BlockNode?) -> BlockNode? {
  match (left, right) {
    (None, node) | (node, None) => node
    (Some(a), Some(b)) => Some(join_nodes(a, b))
  }
}

///|
fn split_node(node : BlockNode, index : Int32) -> (BlockNode?, BlockNode?) {
  if index <= 0 {
    return (None, Some(node))
  }
  if index >= node.blockCount {
    return (Some(node), None)
  }
  let (left, right) = node.children().unwrap()
  if index < left.blockCount {
    let (ll, lr) = split_node(left, index)
    (ll, join_opt(lr, Some(right)))
  } else if index == left.blockCount {
    (Some(left), Some(right))
  } else {
    let (rl, rr) = split_node(right, index - left.blockCount)
    (join_opt(Some(left), rl), rr)
  }
}

///|
fn apply_delta_node(
  node : BlockNode,
  start : Int32,
  page_delta : Int32,
  count_delta : Int32,
  source_delta : Int32,
) -> BlockNode {
  if (page_delta == 0 && count_delta == 0 && source_delta == 0) ||
    start >= node.blockCount {
    return node
  }
  if start <= 0 {
    return node.with_deltas(page_delta, count_delta, source_delta)
  }
  let (left, right) = node.children().unwrap()
  if start < left.blockCount {
    make_branch(
      apply_delta_node(left, start, page_delta, count_delta, source_delta),
      right.with_deltas(page_delta, count_delta, source_delta),
    )
  } else {
    make_branch(
      left,
      apply_delta_node(
        right,
        start - left.blockCount,
        page_delta,
        count_delta,
        source_delta,
      ),
    )
  }
}

///|
fn build_balanced_nodes(leaves : ArrayView[BlockNode]) -> BlockNode? {
  let len = leaves.length()
  if len == 0 {
    None
  } else if len == 1 {
    Some(leaves[0])
  } else {
    let mid = len / 2
    Some(
      make_branch(
        build_balanced_nodes(leaves[0:mid]).unwrap(),
        build_balanced_nodes(leaves[mid:len]).unwrap(),
      ),
    )
  }
}

///|
fn BlockNode::leaf_info_at(self : BlockNode, index : Int32) -> (String, Int32) {
  match self.kind {
    Leaf(key) => (key, self.layoutGeneration)
    Branch(left, right) =>
      if index < left.blockCount {
        left.leaf_info_at(index)
      } else {
        right.leaf_info_at(index - left.blockCount)
      }
  }
}

///|
fn BlockNode::delta_at(
  self : BlockNode,
  index : Int32,
  acc_page : Int32,
  acc_count : Int32,
) -> (Int32, Int32) {
  let page = acc_page + self.lazyPageDelta
  let count = acc_count + self.lazyCountDelta
  match self.kind {
    Leaf(_) => (page, count)
    Branch(left, right) =>
      if index < left.blockCount {
        left.delta_at(index, page, count)
      } else {
        right.delta_at(index - left.blockCount, page, count)
      }
  }
}

///|
fn range_digest_node(
  node : BlockNode,
  offset : Int32,
  start : Int32,
  end : Int32,
) -> BlockDigest {
  let node_end = offset + node.blockCount
  if end <= offset || start >= node_end {
    return BlockDigest::empty()
  }
  if start <= offset && node_end <= end {
    return node.digest()
  }
  match node.kind {
    Leaf(_) => node.digest()
    Branch(left, right) =>
      combine_digest(
        range_digest_node(left, offset, start, end),
        range_digest_node(right, offset + left.blockCount, start, end),
      )
  }
}

///|
fn prefix_lockstep(
  a : BlockNode,
  b : BlockNode,
  require_gen : Bool,
) -> (Int32, PrefixStep, Int32) {
  if physical_equal(a, b) {
    return (a.blockCount, AllMatched, 1)
  }
  match (a.kind, b.kind) {
    (Leaf(ka), Leaf(kb)) => {
      let eq = ka == kb &&
        (!require_gen || a.layoutGeneration == b.layoutGeneration)
      (if eq { 1 } else { 0 }, if eq { AllMatched } else { Mismatch }, 1)
    }
    (Branch(la, ra), Branch(lb, rb)) => {
      if a.blockCount == b.blockCount &&
        a.digest().matches(b.digest(), require_gen) {
        return (a.blockCount, AllMatched, 1)
      }
      if la.blockCount == lb.blockCount {
        let (left_match, left_step, left_cmp) = prefix_lockstep(
          la, lb, require_gen,
        )
        match left_step {
          Mismatch | Misaligned => (left_match, left_step, 1 + left_cmp)
          AllMatched => {
            let (right_match, right_step, right_cmp) = prefix_lockstep(
              ra, rb, require_gen,
            )
            (left_match + right_match, right_step, 1 + left_cmp + right_cmp)
          }
        }
      } else {
        (0, Misaligned, 1)
      }
    }
    _ => {
      let (ka, ga) = a.leaf_info_at(0)
      let (kb, gb) = b.leaf_info_at(0)
      let eq = ka == kb && (!require_gen || ga == gb)
      (if eq { 1 } else { 0 }, if eq { AllMatched } else { Mismatch }, 1)
    }
  }
}

///|
fn paragraph_utf16_length(paragraph : Paragraph) -> Int32 {
  let mut total = 0
  for span in paragraph.spans {
    total += span.text.length()
  }
  total
}

///|
fn table_utf16_length(table : Table, first : Int32, last : Int32) -> Int32 {
  let mut total = 0
  for row in first..<=last {
    for column, cell in table.rows[row] {
      if table.rowSpans[row][column] == 0 {
        continue
      }
      for paragraph in cell {
        total += paragraph_utf16_length(paragraph)
      }
    }
  }
  total
}

///|
fn BodyBlock::utf16_length(self : BodyBlock) -> Int32 {
  match self {
    BodyParagraph(paragraph) => paragraph_utf16_length(paragraph)
    FramedBlocks(_, children) =>
      children.iter().fold(init=0, (sum, child) => sum + child.utf16_length())
    KeptParagraphs(paragraphs, _) =>
      paragraphs
      .iter()
      .fold(init=0, (sum, p) => sum + paragraph_utf16_length(p))
    FloatingTable(table, _) =>
      if table.rows.is_empty() {
        0
      } else {
        table_utf16_length(table, 0, table.rows.length() - 1)
      }
    TableRows(table, first, last) => table_utf16_length(table, first, last)
    TableStart(_) | TableEnd(_) => 0
  }
}

///|
fn block_reusable_height(
  before : PagePosition,
  after : PagePosition,
  pages : Array[PageFrame],
) -> Double {
  if after.page < before.page || before.page < 0 || after.page >= pages.length() {
    return 0.0
  }
  if after.page == before.page {
    return (after.y - before.y).max(0.0)
  }
  let mut height = (pages[before.page].height - before.y).max(0.0)
  for page in (before.page + 1)..<after.page {
    height += pages[page].height
  }
  height + after.y.max(0.0)
}

///|
fn BlockIndex::from_keys(
  blocks : ArrayView[BodyBlock],
  keys : ArrayView[String],
  generation : Int32,
  source_offset~ : Int32 = 0,
  positions~ : ArrayView[PagePosition]? = None,
  pages~ : Array[PageFrame]? = None,
) -> BlockIndex {
  let leaves : Array[BlockNode] = Array(capacity=keys.length())
  let mut offset = source_offset
  for i in 0..<keys.length() {
    let utf16 = blocks[i].utf16_length()
    let height = match (positions, pages) {
      (Some(pos), Some(frames)) if i + 1 < pos.length() =>
        block_reusable_height(pos[i], pos[i + 1], frames)
      _ => 0.0
    }
    leaves.push(
      BlockNode::leaf(
        keys[i],
        utf16,
        offset,
        offset + utf16,
        generation,
        height,
      ),
    )
    offset += utf16
  }
  { root: build_balanced_nodes(leaves[:]), }
}

///|
fn BlockIndex::block_count(self : BlockIndex) -> Int32 {
  self.root.map(node => node.blockCount).unwrap_or(0)
}

///|
fn BlockIndex::units(self : BlockIndex) -> Int32 {
  self.root.map(node => node.nodeCount * BlockIndexNodeUnits).unwrap_or(0)
}

///|
fn BlockIndex::source_start(self : BlockIndex) -> Int32 {
  self.root.map(node => node.sourceStart).unwrap_or(0)
}

///|
fn BlockIndex::source_end(self : BlockIndex) -> Int32 {
  self.root.map(node => node.sourceEnd).unwrap_or(0)
}

///|
fn BlockIndex::max_generation(self : BlockIndex) -> Int32 {
  self.root.map(node => node.layoutGeneration).unwrap_or(0)
}

///|
fn BlockIndex::leaf_info_at(
  self : BlockIndex,
  index : Int32,
) -> (String, Int32) {
  self.root.unwrap().leaf_info_at(index)
}

///|
fn BlockIndex::leaf_eq(
  self : BlockIndex,
  other : BlockIndex,
  idx_a : Int32,
  idx_b : Int32,
  require_gen : Bool,
) -> Bool {
  let (ka, ga) = self.leaf_info_at(idx_a)
  let (kb, gb) = other.leaf_info_at(idx_b)
  ka == kb && (!require_gen || ga == gb)
}

///|
fn BlockIndex::range_digest(
  self : BlockIndex,
  start : Int32,
  end : Int32,
) -> BlockDigest {
  self.root
  .map(root => range_digest_node(root, 0, start, end))
  .unwrap_or(BlockDigest::empty())
}

///|
fn BlockIndex::range_matches(
  self : BlockIndex,
  start : Int32,
  end : Int32,
  other : BlockIndex,
  other_start : Int32,
  other_end : Int32,
  require_gen : Bool,
) -> Bool {
  self
  .range_digest(start, end)
  .matches(other.range_digest(other_start, other_end), require_gen)
}

///|
fn BlockIndex::exact_scan(
  self : BlockIndex,
  other : BlockIndex,
  start : Int32,
  limit : Int32,
  from_end : Bool,
  require_gen : Bool,
) -> (Int32, Int32) {
  let n = self.block_count()
  let m = other.block_count()
  let mut matched = 0
  let mut comparisons = 0
  while start + matched < limit {
    let idx_a = if from_end { n - matched - 1 } else { start + matched }
    let idx_b = if from_end { m - matched - 1 } else { start + matched }
    comparisons += 1
    if self.leaf_eq(other, idx_a, idx_b, require_gen) {
      matched += 1
    } else {
      break
    }
  }
  (if from_end { matched } else { start + matched }, comparisons)
}

///|
fn BlockIndex::find_common_prefix(
  self : BlockIndex,
  other : BlockIndex,
  require_generation~ : Bool = false,
) -> (Int32, Int32) {
  let limit = self.block_count().min(other.block_count())
  if limit == 0 {
    return (0, 0)
  }
  let (matched, step, lockstep_cmp) = prefix_lockstep(
    self.root.unwrap(),
    other.root.unwrap(),
    require_generation,
  )
  let mut comparisons = lockstep_cmp
  match step {
    Mismatch => return (matched, comparisons)
    AllMatched => {
      if matched > 0 {
        comparisons += 1
        if !self.leaf_eq(other, matched - 1, matched - 1, require_generation) {
          let (exact, extra) = self.exact_scan(
            other, 0, limit, false, require_generation,
          )
          return (exact, comparisons + extra)
        }
      }
      return (matched, comparisons)
    }
    Misaligned => ()
  }
  let base = matched
  if base >= limit {
    return (limit, comparisons)
  }
  comparisons += 1
  if self.range_matches(base, limit, other, base, limit, require_generation) {
    comparisons += 1
    if self.leaf_eq(other, limit - 1, limit - 1, require_generation) {
      return (limit, comparisons)
    }
  }
  let mut low = base
  let mut high = limit - 1
  while low < high {
    let mid = low + (high - low + 1) / 2
    comparisons += 1
    let ok = if mid == base + 1 {
      self.leaf_eq(other, base, base, require_generation)
    } else {
      self.range_matches(base, mid, other, base, mid, require_generation)
    }
    if ok {
      low = mid
    } else {
      high = mid - 1
    }
  }
  if low > base {
    comparisons += 1
    if !self.leaf_eq(other, low - 1, low - 1, require_generation) {
      let (exact, extra) = self.exact_scan(
        other, base, limit, false, require_generation,
      )
      return (exact, comparisons + extra)
    }
  }
  (low, comparisons)
}

///|
fn BlockIndex::find_common_suffix(
  self : BlockIndex,
  other : BlockIndex,
  prefix : Int32,
  require_generation~ : Bool = false,
) -> (Int32, Int32) {
  let n = self.block_count()
  let m = other.block_count()
  let limit = n.min(m) - prefix
  if limit <= 0 {
    return (0, 0)
  }
  if limit == 1 {
    let eq = self.leaf_eq(other, n - 1, m - 1, require_generation)
    return (if eq { 1 } else { 0 }, 1)
  }
  let mut comparisons = 1
  if self.range_matches(n - limit, n, other, m - limit, m, require_generation) {
    comparisons += 1
    if self.leaf_eq(other, n - limit, m - limit, require_generation) {
      return (limit, comparisons)
    }
  }
  let mut low = 0
  let mut high = limit - 1
  while low < high {
    let mid = low + (high - low + 1) / 2
    comparisons += 1
    let ok = if mid == 1 {
      self.leaf_eq(other, n - 1, m - 1, require_generation)
    } else {
      self.range_matches(n - mid, n, other, m - mid, m, require_generation)
    }
    if ok {
      low = mid
    } else {
      high = mid - 1
    }
  }
  if low > 0 {
    comparisons += 1
    if !self.leaf_eq(other, n - low, m - low, require_generation) {
      let (exact, extra) = self.exact_scan(
        other, 0, limit, true, require_generation,
      )
      return (exact, comparisons + extra)
    }
  }
  (low, comparisons)
}

///|
fn BlockIndex::apply_delta(
  self : BlockIndex,
  start : Int32,
  page_delta : Int32,
  count_delta : Int32,
  source_delta~ : Int32 = 0,
) -> BlockIndex {
  {
    root: self.root.map(r => {
      apply_delta_node(r, start, page_delta, count_delta, source_delta)
    }),
  }
}

///|
fn BlockIndex::delta_at(self : BlockIndex, index : Int32) -> (Int32, Int32) {
  self.root.map(root => root.delta_at(index, 0, 0)).unwrap_or((0, 0))
}

///|
fn BlockIndex::slice_prefix(self : BlockIndex, count : Int32) -> BlockIndex {
  { root: self.root.bind(root => split_node(root, count).0), }
}

///|
fn BlockIndex::slice_suffix_from(
  self : BlockIndex,
  start : Int32,
) -> BlockIndex {
  { root: self.root.bind(root => split_node(root, start).1), }
}

///|
fn BlockIndex::concat(self : BlockIndex, other : BlockIndex) -> BlockIndex {
  { root: join_opt(self.root, other.root), }
}

///|
fn materialize_node_tail(
  node : BlockNode,
  offset : Int32,
  acc_page : Int32,
  acc_count : Int32,
  start_leaf : Int32,
  base : Array[PagePosition],
  old_start : Int32,
  out_start : Int32,
  out : Array[PagePosition],
) -> Unit {
  if offset + node.blockCount <= start_leaf {
    return
  }
  let page_delta = acc_page + node.lazyPageDelta
  let count_delta = acc_count + node.lazyCountDelta
  match node.kind {
    Leaf(_) => {
      let rel = offset - start_leaf
      let pos = base[old_start + rel]
      out[out_start + rel] = if page_delta == 0 && count_delta == 0 {
        pos
      } else {
        { ..pos, page: pos.page + page_delta, count: pos.count + count_delta, }
      }
    }
    Branch(left, right) => {
      materialize_node_tail(
        left, offset, page_delta, count_delta, start_leaf, base, old_start, out_start,
        out,
      )
      materialize_node_tail(
        right,
        offset + left.blockCount,
        page_delta,
        count_delta,
        start_leaf,
        base,
        old_start,
        out_start,
        out,
      )
    }
  }
}

///|
fn BlockIndex::materialize_tail(
  self : BlockIndex,
  start_leaf : Int32,
  base : Array[PagePosition],
  old_start : Int32,
  out : Array[PagePosition],
) -> Unit {
  if self.root is Some(root) {
    materialize_node_tail(
      root,
      0,
      0,
      0,
      start_leaf,
      base,
      old_start,
      start_leaf + 1,
      out,
    )
  }
}

///|
fn clear_deltas_node(node : BlockNode) -> BlockNode {
  let cleared = if node.lazyPageDelta == 0 && node.lazyCountDelta == 0 {
    node
  } else {
    { ..node, lazyPageDelta: 0, lazyCountDelta: 0, }
  }
  match cleared.kind {
    Leaf(_) => cleared
    Branch(left, right) => {
      let next_left = clear_deltas_node(left)
      let next_right = clear_deltas_node(right)
      if physical_equal(next_left, left) && physical_equal(next_right, right) {
        cleared
      } else {
        { ..cleared, kind: Branch(next_left, next_right), }
      }
    }
  }
}

///|
fn BlockIndex::rebuild_with_reuse(
  old : BlockIndex?,
  blocks : Array[BodyBlock],
  keys : Array[String],
  prefix : Int32,
  positions : Array[PagePosition],
  pages : Array[PageFrame],
  tail : (Int32, Int32, Int32, Int32, Bool)?,
) -> BlockIndex {
  let generation = old.map(idx => idx.max_generation() + 1).unwrap_or(1)
  match (old, tail) {
    (
      Some(old_idx),
      Some((mid_end, old_tail_start, page_delta, count_delta, rebase_tail)),
    ) => {
      let prefix_tree = old_idx.slice_prefix(prefix)
      let mid_tree = BlockIndex::from_keys(
        blocks[prefix:mid_end],
        keys[prefix:mid_end],
        generation,
        source_offset=prefix_tree.source_end(),
        positions=Some(positions[prefix:mid_end + 1]),
        pages=Some(pages),
      )
      let raw_tail = old_idx.slice_suffix_from(old_tail_start)
      let base_tail = if rebase_tail {
        { root: raw_tail.root.map(clear_deltas_node), }
      } else {
        raw_tail
      }
      let target_tail_start = if mid_end > prefix {
        mid_tree.source_end()
      } else {
        prefix_tree.source_end()
      }
      let shifted_tail = base_tail.apply_delta(
        0,
        page_delta,
        count_delta,
        source_delta=target_tail_start - base_tail.source_start(),
      )
      prefix_tree.concat(mid_tree).concat(shifted_tail)
    }
    (Some(old_idx), None) => {
      let prefix_tree = old_idx.slice_prefix(prefix)
      let reflowed = BlockIndex::from_keys(
        blocks[prefix:],
        keys[prefix:],
        generation,
        source_offset=prefix_tree.source_end(),
        positions=Some(positions[prefix:]),
        pages=Some(pages),
      )
      prefix_tree.concat(reflowed)
    }
    (None, _) =>
      BlockIndex::from_keys(
        blocks[:],
        keys[:],
        generation,
        positions=Some(positions[:]),
        pages=Some(pages),
      )
  }
}
