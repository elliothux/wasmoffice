///|
/// Immutable resume point captured at an RFC 1951 DEFLATE block boundary.
pub(all) struct InflatePoint {
  identity : EntryIdentity?
  compressed_offset : Int64
  bit_buf : Int32
  bit_count : Int32
  decoded_offset : Int64
  window : Bytes
  crc : UInt32
  crc_valid : Bool
}

///|
#derive(Eq, Debug)
pub(all) enum SeekStatus {
  NeedMoreInput
  NeedMoreOutput
  BlockBoundary
  Done
}

///|
pub extend SeekStatus with Eq::{equal, not_equal}

///|
pub extend SeekStatus with Debug::{to_repr}

///|
priv enum SeekMode {
  AtBlock
  InStored
  InHuffman
  Done
}

///|
priv struct HuffTable {
  // Fast lookup table indexed by LSB-first 9-bit peek: (sym << 4) | len
  // len == 0 means invalid code; sym >= 0 means direct hit.
  fast : FixedArray[Int32]
  counts : FixedArray[Int32]
  symbols : FixedArray[Int32]
  mut max_bits : Int32
}

///|
const SeekFastBits : Int32 = 9

///|
const SeekFastSize : Int32 = 512

///|
const SeekFastMask : Int32 = 511

///|
const SeekWindowSize : Int32 = 32768

///|
const SeekWindowMask : Int32 = 32767

///|
const SeekMaxBits : Int32 = 15

///|
let seek_len_base : FixedArray[Int32] = [
  3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83,
  99, 115, 131, 163, 195, 227, 258,
]

///|
let seek_len_extra : FixedArray[Int32] = [
  0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5,
  5, 0,
]

///|
let seek_dist_base : FixedArray[Int32] = [
  1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769,
  1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577,
]

///|
let seek_dist_extra : FixedArray[Int32] = [
  0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11,
  12, 12, 13, 13,
]

///|
let seek_cl_order : FixedArray[Int32] = [
  16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15,
]

///|
fn HuffTable::empty(max_syms : Int32) -> HuffTable {
  {
    fast: FixedArray::make(SeekFastSize, 0),
    counts: FixedArray::make(SeekMaxBits + 1, 0),
    symbols: FixedArray::make(max_syms, 0),
    max_bits: 0,
  }
}

///|
fn reverse_bits(code : Int32, bits : Int32) -> Int32 {
  let mut x = code
  let mut r = 0
  for _ in 0..<bits {
    r = (r << 1) | (x & 1)
    x = x >> 1
  }
  r
}

///|
fn HuffTable::build(
  self : HuffTable,
  lengths : FixedArray[Int32],
  count : Int32,
  allow_incomplete~ : Bool = false,
) -> Bool {
  self.fast.fill(0)
  self.counts.fill(0)
  let mut max_b = 0
  for i in 0..<count {
    let len = lengths[i]
    if len < 0 || len > SeekMaxBits {
      return false
    }
    if len > 0 {
      self.counts[len] += 1
      if len > max_b {
        max_b = len
      }
    }
  }
  self.max_bits = max_b
  if max_b == 0 {
    return allow_incomplete
  }
  // Check oversubscription / completeness per RFC 1951 section 3.2.2
  let mut left = 1
  for bits in 1..<=SeekMaxBits {
    left = (left << 1) - self.counts[bits]
    if left < 0 {
      return false
    }
  }
  if left > 0 && !allow_incomplete {
    // Allow single-symbol trees (e.g. distance tree with 1 code of length 1).
    let mut nonzero = 0
    for i in 0..<count {
      if lengths[i] > 0 {
        nonzero += 1
      }
    }
    if !(nonzero == 1 && max_b == 1) {
      return false
    }
  }
  let offsets = FixedArray::make(SeekMaxBits + 1, 0)
  let next_code = FixedArray::make(SeekMaxBits + 1, 0)
  let mut code = 0
  let mut sym_pos = 0
  for bits in 1..<=max_b {
    code = (code + self.counts[bits - 1]) << 1
    next_code[bits] = code
    offsets[bits] = sym_pos
    sym_pos += self.counts[bits]
  }
  for sym in 0..<count {
    let len = lengths[sym]
    if len == 0 {
      continue
    }
    let idx = offsets[len]
    offsets[len] = idx + 1
    self.symbols[idx] = sym
    let c = next_code[len]
    next_code[len] = c + 1
    if len <= SeekFastBits {
      let rev = reverse_bits(c, len)
      let entry = (sym << 4) | len
      let step = 1 << len
      let mut slot = rev
      while slot < SeekFastSize {
        self.fast[slot] = entry
        slot += step
      }
    }
  }
  true
}

///|
fn build_fixed_litlen() -> HuffTable {
  let lens = FixedArray::make(288, 0)
  for i in 0..<=143 {
    lens[i] = 8
  }
  for i in 144..<=255 {
    lens[i] = 9
  }
  for i in 256..<=279 {
    lens[i] = 7
  }
  for i in 280..<=287 {
    lens[i] = 8
  }
  let table = HuffTable::empty(288)
  ignore(table.build(lens, 288))
  table
}

///|
fn build_fixed_dist() -> HuffTable {
  let lens = FixedArray::make(32, 5)
  let table = HuffTable::empty(32)
  ignore(table.build(lens, 32))
  table
}

///|
let seek_fixed_litlen : HuffTable = build_fixed_litlen()

///|
let seek_fixed_dist : HuffTable = build_fixed_dist()

///|
/// Streaming RFC 1951 raw-DEFLATE decoder with exact block-boundary checkpoints.
struct SeekInflater {
  mut mode : SeekMode
  mut bitbuf : Int32
  mut bit_count : Int32
  mut total_in : Int64
  mut decoded : Int64
  mut final_block : Bool
  mut stored_remaining : Int32
  mut hl : HuffTable
  mut hd : HuffTable
  window : FixedArray[Byte]
  mut wpos : Int32
  mut filled : Bool
  dyn_litlen : HuffTable
  dyn_dist : HuffTable
  dyn_cl : HuffTable
  clbits : FixedArray[Int32]
  codebits : FixedArray[Int32]
  mut copy_remaining : Int32
  mut copy_dist : Int32
  mut staged : Array[Byte]
  mut last_consumed : Int32
  mut last_produced : Int32
  mut failed : String?
}

///|
pub fn SeekInflater::new() -> SeekInflater {
  {
    mode: AtBlock,
    bitbuf: 0,
    bit_count: 0,
    total_in: 0L,
    decoded: 0L,
    final_block: false,
    stored_remaining: 0,
    hl: seek_fixed_litlen,
    hd: seek_fixed_dist,
    window: FixedArray::make(SeekWindowSize, b'\x00'),
    wpos: 0,
    filled: false,
    dyn_litlen: HuffTable::empty(288),
    dyn_dist: HuffTable::empty(32),
    dyn_cl: HuffTable::empty(19),
    clbits: FixedArray::make(19, 0),
    codebits: FixedArray::make(320, 0),
    copy_remaining: 0,
    copy_dist: 0,
    staged: [],
    last_consumed: 0,
    last_produced: 0,
    failed: None,
  }
}

///|
pub fn SeekInflater::from_point(point : InflatePoint) -> SeekInflater {
  let infl = SeekInflater::new()
  infl.bitbuf = point.bit_buf & ((1 << point.bit_count) - 1)
  infl.bit_count = point.bit_count
  infl.total_in = point.compressed_offset
  infl.decoded = point.decoded_offset
  let len = point.window.length().min(SeekWindowSize)
  let src_start = point.window.length() - len
  for i in 0..<len {
    infl.window[i] = point.window[src_start + i]
  }
  if len >= SeekWindowSize {
    infl.wpos = 0
    infl.filled = true
  } else {
    infl.wpos = len
    infl.filled = false
  }
  infl
}

///|
pub fn SeekInflater::last_consumed(self : SeekInflater) -> Int32 {
  self.last_consumed
}

///|
pub fn SeekInflater::last_produced(self : SeekInflater) -> Int32 {
  self.last_produced
}

///|
pub fn SeekInflater::decoded_offset(self : SeekInflater) -> Int64 {
  self.decoded
}

///|
pub fn SeekInflater::snapshot(
  self : SeekInflater,
  identity~ : EntryIdentity? = None,
  crc~ : UInt32 = 0U,
  crc_valid~ : Bool = false,
) -> InflatePoint? {
  guard self.mode is AtBlock && !self.final_block else { return None }
  let unread_bytes = self.bit_count / 8
  let leftover_bits = self.bit_count % 8
  let compressed_offset = self.total_in - unread_bytes.to_int64()
  let bit_buf = self.bitbuf & ((1 << leftover_bits) - 1)
  let hist_len = if self.filled { SeekWindowSize } else { self.wpos }
  let hist = FixedArray::make(hist_len, b'\x00')
  if self.filled {
    let tail = SeekWindowSize - self.wpos
    self.window.blit_to(hist, len=tail, src_offset=self.wpos, dst_offset=0)
    if self.wpos > 0 {
      self.window.blit_to(hist, len=self.wpos, src_offset=0, dst_offset=tail)
    }
  } else if hist_len > 0 {
    self.window.blit_to(hist, len=hist_len)
  }
  Some({
    identity,
    compressed_offset,
    bit_buf,
    bit_count: leftover_bits,
    decoded_offset: self.decoded,
    window: Bytes::from_array(hist),
    crc,
    crc_valid,
  })
}

///|
fn SeekInflater::write_byte(
  self : SeekInflater,
  byte : Byte,
  out : FixedArray[Byte],
  out_pos : Int32,
) -> Unit {
  self.window[self.wpos] = byte
  self.wpos = (self.wpos + 1) & SeekWindowMask
  if self.wpos == 0 {
    self.filled = true
  }
  out[out_pos] = byte
  self.decoded += 1L
}

///|
fn SeekInflater::drain_copy(
  self : SeekInflater,
  out : FixedArray[Byte],
  out_pos : Int32,
) -> Int32 {
  let mut pos = out_pos
  let avail = out.length() - pos
  if self.copy_remaining <= 0 || avail <= 0 {
    return pos
  }
  let take = self.copy_remaining.min(avail)
  let dist = self.copy_dist
  for _ in 0..<take {
    let src = (self.wpos - dist) & SeekWindowMask
    let byte = self.window[src]
    self.write_byte(byte, out, pos)
    pos += 1
  }
  self.copy_remaining -= take
  pos
}

///|
fn SeekInflater::ensure_bits(
  self : SeekInflater,
  n : Int32,
  input : BytesView,
  in_pos : Ref[Int32],
) -> Bool {
  if n == 0 {
    return true
  }
  while self.bit_count < n {
    if in_pos.val >= input.length() {
      return false
    }
    let byte = input[in_pos.val].to_int()
    in_pos.val += 1
    self.total_in += 1L
    self.bitbuf = self.bitbuf | (byte << self.bit_count)
    self.bit_count += 8
  }
  true
}

///|
fn SeekInflater::peek_bits(self : SeekInflater, n : Int32) -> Int32 {
  self.bitbuf & ((1 << n) - 1)
}

///|
fn SeekInflater::drop_bits(self : SeekInflater, n : Int32) -> Unit {
  self.bitbuf = (self.bitbuf.reinterpret_as_uint() >> n).reinterpret_as_int()
  self.bit_count -= n
}

///|
fn SeekInflater::decode_symbol(
  self : SeekInflater,
  table : HuffTable,
  input : BytesView,
  in_pos : Ref[Int32],
) -> Int32 raise @failure.Failure {
  // Returns -1 when more input is required (leaving bit state untouched).
  while self.bit_count < SeekMaxBits && in_pos.val < input.length() {
    let byte = input[in_pos.val].to_int()
    in_pos.val += 1
    self.total_in += 1L
    self.bitbuf = self.bitbuf | (byte << self.bit_count)
    self.bit_count += 8
  }
  if self.bit_count == 0 {
    return -1
  }
  let fast = table.fast[self.bitbuf & SeekFastMask]
  let fast_len = fast & 15
  if fast_len > 0 {
    if fast_len > self.bit_count {
      return -1
    }
    let sym = (fast.reinterpret_as_uint() >> 4).reinterpret_as_int()
    self.drop_bits(fast_len)
    return sym
  }
  // Slow path for codes longer than SeekFastBits (up to 15 bits).
  let mut code = 0
  let mut first = 0
  let mut index = 0
  let limit = table.max_bits
  for len in 1..<=limit {
    if len > self.bit_count {
      return -1
    }
    code = (code << 1) | ((self.bitbuf >> (len - 1)) & 1)
    let count = table.counts[len]
    if code - count < first {
      let sym = table.symbols[index + (code - first)]
      self.drop_bits(len)
      return sym
    }
    index += count
    first = (first + count) << 1
  }
  @failure.reject("malformed-package", "corrupt: invalid Huffman code")
}

///|
fn SeekInflater::read_aligned_byte(
  self : SeekInflater,
  input : BytesView,
  in_pos : Ref[Int32],
) -> Int32? {
  if self.bit_count >= 8 {
    let b = self.bitbuf & 0xff
    self.drop_bits(8)
    return Some(b)
  }
  if in_pos.val >= input.length() {
    return None
  }
  let b = input[in_pos.val].to_int()
  in_pos.val += 1
  self.total_in += 1L
  Some(b)
}

///|
fn SeekInflater::step_at_block(
  self : SeekInflater,
  input : BytesView,
  in_pos : Ref[Int32],
  end : Bool,
) -> Bool raise @failure.Failure {
  let saved_buf = self.bitbuf
  let saved_cnt = self.bit_count
  let saved_in = in_pos.val
  let saved_total = self.total_in
  fn restore() -> Bool {
    self.bitbuf = saved_buf
    self.bit_count = saved_cnt
    in_pos.val = saved_in
    self.total_in = saved_total
    false
  }
  if !self.ensure_bits(3, input, in_pos) {
    if end {
      @failure.reject("malformed-package", "truncated DEFLATE block header")
    }
    return restore()
  }
  let header = self.peek_bits(3)
  let bfinal = (header & 1) != 0
  let btype = header >> 1
  self.drop_bits(3)
  match btype {
    0 => {
      // Stored block: align to byte boundary, read LEN and NLEN.
      let align = self.bit_count & 7
      if align != 0 {
        self.drop_bits(align)
      }
      guard self.read_aligned_byte(input, in_pos) is Some(l0) &&
        self.read_aligned_byte(input, in_pos) is Some(l1) &&
        self.read_aligned_byte(input, in_pos) is Some(n0) &&
        self.read_aligned_byte(input, in_pos) is Some(n1) else {
        if end {
          @failure.reject("malformed-package", "truncated stored block header")
        }
        return restore()
      }
      let len = l0 | (l1 << 8)
      let nlen = n0 | (n1 << 8)
      guard (len ^ nlen) == 0xffff else {
        @failure.reject("malformed-package", "corrupt stored block length")
      }
      self.final_block = bfinal
      self.stored_remaining = len
      self.mode = if len == 0 {
        if bfinal {
          Done
        } else {
          AtBlock
        }
      } else {
        InStored
      }
      true
    }
    1 => {
      self.final_block = bfinal
      self.hl = seek_fixed_litlen
      self.hd = seek_fixed_dist
      self.mode = InHuffman
      true
    }
    2 => {
      if !self.ensure_bits(14, input, in_pos) {
        if end {
          @failure.reject(
            "malformed-package", "truncated dynamic Huffman header",
          )
        }
        return restore()
      }
      let hlit = self.peek_bits(5) + 257
      self.drop_bits(5)
      let hdist = self.peek_bits(5) + 1
      self.drop_bits(5)
      let hclen = self.peek_bits(4) + 4
      self.drop_bits(4)
      guard hlit <= 286 && hdist <= 30 else {
        @failure.reject("malformed-package", "corrupt Huffman table counts")
      }
      self.clbits.fill(0)
      for i in 0..<hclen {
        if !self.ensure_bits(3, input, in_pos) {
          if end {
            @failure.reject("malformed-package", "truncated code-length table")
          }
          return restore()
        }
        self.clbits[seek_cl_order[i]] = self.peek_bits(3)
        self.drop_bits(3)
      }
      guard self.dyn_cl.build(self.clbits, 19, allow_incomplete=true) else {
        @failure.reject("malformed-package", "corrupt code-length Huffman tree")
      }
      let total = hlit + hdist
      self.codebits.fill(0)
      let mut idx = 0
      while idx < total {
        let sym = self.decode_symbol(self.dyn_cl, input, in_pos)
        if sym < 0 {
          if end {
            @failure.reject(
              "malformed-package", "truncated dynamic code lengths",
            )
          }
          return restore()
        }
        if sym < 16 {
          self.codebits[idx] = sym
          idx += 1
        } else if sym == 16 {
          guard idx > 0 else {
            @failure.reject(
              "malformed-package", "corrupt repeat code length at start",
            )
          }
          if !self.ensure_bits(2, input, in_pos) {
            if end {
              @failure.reject(
                "malformed-package", "truncated repeat code length",
              )
            }
            return restore()
          }
          let rep = 3 + self.peek_bits(2)
          self.drop_bits(2)
          guard idx + rep <= total else {
            @failure.reject(
              "malformed-package", "corrupt repeat code length overflow",
            )
          }
          let prev = self.codebits[idx - 1]
          for _ in 0..<rep {
            self.codebits[idx] = prev
            idx += 1
          }
        } else {
          let (extra, base) = if sym == 17 { (3, 3) } else { (7, 11) }
          if !self.ensure_bits(extra, input, in_pos) {
            if end {
              @failure.reject(
                "malformed-package", "truncated zero repeat code length",
              )
            }
            return restore()
          }
          let rep = base + self.peek_bits(extra)
          self.drop_bits(extra)
          guard idx + rep <= total else {
            @failure.reject(
              "malformed-package", "corrupt zero repeat code length overflow",
            )
          }
          idx += rep
        }
      }
      guard self.codebits[256] > 0 else {
        @failure.reject(
          "malformed-package", "corrupt Huffman tree missing end-of-block",
        )
      }
      let litlen_lens = FixedArray::make(hlit, 0)
      for i in 0..<hlit {
        litlen_lens[i] = self.codebits[i]
      }
      guard self.dyn_litlen.build(litlen_lens, hlit) else {
        @failure.reject(
          "malformed-package", "corrupt literal/length Huffman tree",
        )
      }
      let dist_lens = FixedArray::make(hdist, 0)
      let mut dist_nonzero = 0
      for i in 0..<hdist {
        dist_lens[i] = self.codebits[hlit + i]
        if dist_lens[i] > 0 {
          dist_nonzero += 1
        }
      }
      if dist_nonzero == 0 {
        self.dyn_dist.fast.fill(0)
        self.dyn_dist.counts.fill(0)
        self.dyn_dist.max_bits = 0
      } else {
        guard self.dyn_dist.build(dist_lens, hdist) else {
          @failure.reject("malformed-package", "corrupt distance Huffman tree")
        }
      }
      self.final_block = bfinal
      self.hl = self.dyn_litlen
      self.hd = self.dyn_dist
      self.mode = InHuffman
      true
    }
    _ => @failure.reject("malformed-package", "corrupt DEFLATE block type")
  }
}

///|
pub fn SeekInflater::step(
  self : SeekInflater,
  input : BytesView,
  output : FixedArray[Byte],
  end~ : Bool = false,
  stop_at_block~ : Bool = false,
) -> SeekStatus raise @failure.Failure {
  if self.failed is Some(msg) {
    @failure.reject("malformed-package", msg)
  }
  let staged_len = self.staged.length()
  let combined = if staged_len == 0 {
    input
  } else {
    let merged = FixedArray::make(staged_len + input.length(), b'\x00')
    for i in 0..<staged_len {
      merged[i] = self.staged[i]
    }
    merged.blit_from_bytesview(staged_len, input)
    Bytes::from_array(merged)[:]
  }
  let in_pos = Ref(0)
  let mut out_pos = 0
  let result = try {
    out_pos = self.drain_copy(output, out_pos)
    if self.copy_remaining > 0 {
      NeedMoreOutput
    } else {
      for ;; {
        match self.mode {
          Done => break Done
          AtBlock =>
            if !self.step_at_block(combined, in_pos, end) {
              break NeedMoreInput
            } else if self.mode is Done {
              break Done
            } else if self.mode is AtBlock && stop_at_block {
              break BlockBoundary
            }
          InStored => {
            while self.stored_remaining > 0 && out_pos < output.length() {
              guard self.read_aligned_byte(combined, in_pos) is Some(b) else {
                if end {
                  @failure.reject(
                    "malformed-package", "truncated stored block payload",
                  )
                }
                break
              }
              self.write_byte(b.to_byte(), output, out_pos)
              out_pos += 1
              self.stored_remaining -= 1
            }
            if self.stored_remaining == 0 {
              if self.final_block {
                self.mode = Done
                break Done
              }
              self.mode = AtBlock
              if stop_at_block {
                break BlockBoundary
              }
            } else if out_pos >= output.length() {
              break NeedMoreOutput
            } else {
              break NeedMoreInput
            }
          }
          InHuffman => {
            if out_pos >= output.length() {
              break NeedMoreOutput
            }
            let saved_buf = self.bitbuf
            let saved_cnt = self.bit_count
            let saved_in = in_pos.val
            let saved_total = self.total_in
            let sym = self.decode_symbol(self.hl, combined, in_pos)
            if sym < 0 {
              self.bitbuf = saved_buf
              self.bit_count = saved_cnt
              in_pos.val = saved_in
              self.total_in = saved_total
              if end {
                @failure.reject("malformed-package", "truncated Huffman symbol")
              }
              break NeedMoreInput
            }
            if sym < 256 {
              self.write_byte(sym.to_byte(), output, out_pos)
              out_pos += 1
            } else if sym == 256 {
              if self.final_block {
                self.mode = Done
                break Done
              }
              self.mode = AtBlock
              if stop_at_block {
                break BlockBoundary
              }
            } else if sym <= 285 {
              let lidx = sym - 257
              let lextra = seek_len_extra[lidx]
              if !self.ensure_bits(lextra, combined, in_pos) {
                self.bitbuf = saved_buf
                self.bit_count = saved_cnt
                in_pos.val = saved_in
                self.total_in = saved_total
                if end {
                  @failure.reject("malformed-package", "truncated match length")
                }
                break NeedMoreInput
              }
              let length = seek_len_base[lidx] + self.peek_bits(lextra)
              self.drop_bits(lextra)
              guard self.hd.max_bits > 0 else {
                @failure.reject(
                  "malformed-package", "corrupt distance code in empty tree",
                )
              }
              let dsym = self.decode_symbol(self.hd, combined, in_pos)
              if dsym < 0 {
                self.bitbuf = saved_buf
                self.bit_count = saved_cnt
                in_pos.val = saved_in
                self.total_in = saved_total
                if end {
                  @failure.reject(
                    "malformed-package", "truncated distance symbol",
                  )
                }
                break NeedMoreInput
              }
              guard dsym < 30 else {
                @failure.reject("malformed-package", "corrupt distance symbol")
              }
              let dextra = seek_dist_extra[dsym]
              if !self.ensure_bits(dextra, combined, in_pos) {
                self.bitbuf = saved_buf
                self.bit_count = saved_cnt
                in_pos.val = saved_in
                self.total_in = saved_total
                if end {
                  @failure.reject(
                    "malformed-package", "truncated match distance",
                  )
                }
                break NeedMoreInput
              }
              let dist = seek_dist_base[dsym] + self.peek_bits(dextra)
              self.drop_bits(dextra)
              guard dist <=
                (if self.filled { SeekWindowSize } else { self.wpos }) else {
                @failure.reject(
                  "malformed-package", "corrupt match distance exceeds window",
                )
              }
              self.copy_remaining = length
              self.copy_dist = dist
              out_pos = self.drain_copy(output, out_pos)
              if self.copy_remaining > 0 {
                break NeedMoreOutput
              }
            } else {
              @failure.reject(
                "malformed-package", "corrupt literal/length symbol",
              )
            }
          }
        }
      }
    }
  } catch {
    @failure.Failure(message~, ..) as err => {
      self.failed = Some(message)
      raise err
    }
  }
  match result {
    NeedMoreInput => {
      let rest : Array[Byte] = []
      for i in in_pos.val..<combined.length() {
        rest.push(combined[i])
      }
      self.staged = rest
      self.last_consumed = input.length()
    }
    _ =>
      if in_pos.val < staged_len {
        let rest : Array[Byte] = []
        for i in in_pos.val..<staged_len {
          rest.push(self.staged[i])
        }
        self.staged = rest
        self.last_consumed = 0
      } else {
        self.staged = []
        self.last_consumed = in_pos.val - staged_len
      }
  }
  self.last_produced = out_pos
  result
}
