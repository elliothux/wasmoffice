///|
let crc32_table : FixedArray[UInt32] = {
  let table = FixedArray::make(256, 0U)
  for n in 0..<256 {
    let mut c = n.reinterpret_as_uint()
    for _ in 0..<8 {
      if (c & 1U) != 0U {
        c = 0xedb88320U ^ (c >> 1)
      } else {
        c = c >> 1
      }
    }
    table[n] = c
  }
  table
}

///|
fn crc32_update(prev : UInt32, data : BytesView) -> UInt32 {
  let mut state = prev ^ 0xffffffffU
  for i in 0..<data.length() {
    let idx = ((state ^ data[i].to_int().reinterpret_as_uint()) & 0xffU).reinterpret_as_int()
    state = (state >> 8) ^ crc32_table[idx]
  }
  state ^ 0xffffffffU
}

///|
/// Sequential or checkpoint-resumed inflate of one entry.
/// Only streams started at decoded offset 0 mark the entry fully verified.
/// Streams resumed from a checkpoint with `crc_valid` still verify the running CRC at EOF.
struct EntryStream {
  archive : Package
  name : String
  identity : EntryIdentity
  is_stored : Bool
  started_at_zero : Bool
  crc_valid : Bool
  mut offset : Int64
  mut decoded_offset : Int64
  inflater : SeekInflater?
  scratch : FixedArray[Byte]
  mut crc : UInt32
  mut checkpoint_requested : Bool
  mut captured_point : InflatePoint?
  mut input_buf : Bytes
  mut input_pos : Int32
  mut input_final : Bool
  mut done : Bool
}

///|
pub fn EntryStream::identity(self : EntryStream) -> EntryIdentity {
  self.identity
}

///|
pub fn EntryStream::is_stored(self : EntryStream) -> Bool {
  self.is_stored
}

///|
pub fn EntryStream::decoded_offset(self : EntryStream) -> Int64 {
  self.decoded_offset
}

///|
pub fn EntryStream::request_checkpoint(self : EntryStream) -> Unit {
  if !self.is_stored && !self.done {
    self.checkpoint_requested = true
  }
}

///|
pub fn EntryStream::take_checkpoint(self : EntryStream) -> InflatePoint? {
  let point = self.captured_point
  self.captured_point = None
  point
}

///|
pub fn Package::open_entry_stream(
  self : Package,
  name : String,
) -> EntryStream raise @failure.Failure {
  self.check()
  guard self.index.get(name) is Some(entry) else {
    @failure.reject("missing-part", "Entry does not exist", part=name)
  }
  guard entry.decoded <= self.budget.entry_bytes else {
    @failure.reject("limit-exceeded", "Entry decode budget exceeded", part=name)
  }
  let stored = entry.compression == 0
  if !stored && entry.decoded > 268435456L {
    @failure.reject(
      "limit-exceeded",
      "Deflated entry exceeds the in-memory inflate budget",
      part=name,
    )
  }
  let scratch_size = if stored {
    1
  } else {
    entry.decoded.min(EntryChunkBytes.to_int64()).max(1L).to_int()
  }
  {
    archive: self,
    name,
    identity: self.entry_identity(name),
    is_stored: stored,
    started_at_zero: true,
    crc_valid: true,
    offset: 0L,
    decoded_offset: 0L,
    inflater: if stored {
      None
    } else {
      Some(SeekInflater::new())
    },
    scratch: FixedArray::make(scratch_size, b'\x00'),
    crc: 0U,
    checkpoint_requested: false,
    captured_point: None,
    input_buf: b"",
    input_pos: 0,
    input_final: false,
    done: false,
  }
}

///|
/// Opens a stored entry directly at a decoded byte offset.
/// Deflated entries cannot seek to arbitrary offsets without a recovery point.
pub fn Package::open_entry_stream_at_offset(
  self : Package,
  name : String,
  offset : Int64,
) -> EntryStream raise @failure.Failure {
  self.check()
  guard self.index.get(name) is Some(entry) else {
    @failure.reject("missing-part", "Entry does not exist", part=name)
  }
  guard entry.compression == 0 && entry.compressed == entry.decoded else {
    @failure.reject(
      "invalid-operation",
      "Cannot seek deflated entry to arbitrary byte offset",
      part=name,
    )
  }
  guard offset >= 0L && offset <= entry.decoded else {
    @failure.reject(
      "malformed-package",
      "Entry seek offset out of bounds",
      part=name,
    )
  }
  {
    archive: self,
    name,
    identity: self.entry_identity(name),
    is_stored: true,
    started_at_zero: offset == 0L,
    crc_valid: offset == 0L,
    offset,
    decoded_offset: offset,
    inflater: None,
    scratch: FixedArray::make(1, b'\x00'),
    crc: 0U,
    checkpoint_requested: false,
    captured_point: None,
    input_buf: b"",
    input_pos: 0,
    input_final: false,
    done: false,
  }
}

///|
/// Opens a deflated entry at a previously captured block-boundary recovery point.
/// The point itself carries the owning entry identity and running CRC state.
pub fn Package::open_entry_stream_at_point(
  self : Package,
  name : String,
  point : InflatePoint,
) -> EntryStream raise @failure.Failure {
  self.check()
  guard self.index.get(name) is Some(entry) else {
    @failure.reject("missing-part", "Entry does not exist", part=name)
  }
  let expected = self.entry_identity(name)
  guard point.identity == Some(expected) else {
    @failure.reject(
      "invalid-source",
      "Inflate recovery point does not match source entry",
      part=name,
    )
  }
  guard entry.compression == 8 else {
    @failure.reject(
      "invalid-operation",
      "Recovery point requires a deflated entry",
      part=name,
    )
  }
  guard point.compressed_offset >= 0L &&
    point.compressed_offset <= entry.compressed &&
    point.decoded_offset >= 0L &&
    point.decoded_offset <= entry.decoded &&
    point.bit_count >= 0 &&
    point.bit_count <= 7 else {
    @failure.reject(
      "malformed-package",
      "Invalid inflate recovery point",
      part=name,
    )
  }
  let scratch_size = entry.decoded
    .min(EntryChunkBytes.to_int64())
    .max(1L)
    .to_int()
  {
    archive: self,
    name,
    identity: expected,
    is_stored: false,
    started_at_zero: point.decoded_offset == 0L,
    crc_valid: point.crc_valid || point.decoded_offset == 0L,
    offset: point.compressed_offset,
    decoded_offset: point.decoded_offset,
    inflater: Some(SeekInflater::from_point(point)),
    scratch: FixedArray::make(scratch_size, b'\x00'),
    crc: if point.decoded_offset == 0L {
      0U
    } else {
      point.crc
    },
    checkpoint_requested: false,
    captured_point: None,
    input_buf: b"",
    input_pos: 0,
    input_final: false,
    done: false,
  }
}

///|
/// Returns inflated bytes from the next compressed chunk, and whether the entry ended.
pub fn EntryStream::pull(
  self : EntryStream,
) -> (Bytes, Bool) raise @failure.Failure {
  guard !self.done else { return (b"", true) }
  self.archive.check()
  let entry = self.archive.index[self.name]
  let ceiling = entry.decoded.min(268435456L)
  let start_decoded = self.decoded_offset
  let parts : Array[Bytes] = []
  let mut produced_total = 0L
  let mut compressed_read = 0L
  let finished = match self.inflater {
    Some(inflater) => {
      let mut done = false
      for ;; {
        if self.input_pos >= self.input_buf.length() {
          if self.offset < entry.compressed {
            if produced_total > 0L {
              break
            }
            let length = (entry.compressed - self.offset)
              .min(EntryChunkBytes.to_int64())
              .to_int()
            // Perform host range read BEFORE mutating any stream state so retries are clean.
            let loaded = self.archive.source.read(
              entry.payload + self.offset,
              length,
            )
            self.input_buf = loaded.to_owned()
            self.input_pos = 0
            self.input_final = self.offset + length.to_int64() ==
              entry.compressed
            self.offset += length.to_int64()
            compressed_read += length.to_int64()
          } else {
            self.input_final = true
          }
        }
        let input_view : BytesView = if self.input_pos >=
          self.input_buf.length() {
          b""[:]
        } else {
          self.input_buf[self.input_pos:]
        }
        let stop_at_block = self.checkpoint_requested &&
          self.captured_point is None
        let status = inflater.step(
          input_view,
          self.scratch,
          end=self.input_final,
          stop_at_block~,
        )
        let produced = inflater.last_produced()
        let consumed = inflater.last_consumed()
        self.input_pos += consumed
        if produced > 0 {
          let next_total = produced_total + produced.to_int64()
          guard start_decoded + next_total <= ceiling &&
            start_decoded + next_total <= entry.decoded else {
            @failure.reject(
              "limit-exceeded",
              "Entry decode budget exceeded",
              part=self.name,
            )
          }
          let copy = FixedArray::make(produced, b'\x00')
          self.scratch.blit_to(copy, len=produced)
          let owned = Bytes::from_array(copy)
          if self.crc_valid {
            self.crc = crc32_update(self.crc, owned)
          }
          parts.push(owned)
          produced_total = next_total
        }
        match status {
          BlockBoundary => {
            if self.checkpoint_requested && self.captured_point is None {
              self.captured_point = inflater.snapshot(
                identity=Some(self.identity),
                crc=self.crc,
                crc_valid=self.crc_valid,
              )
              self.checkpoint_requested = false
            }
            if produced_total >= EntryChunkBytes.to_int64() {
              break
            }
            continue
          }
          NeedMoreOutput =>
            if produced_total >= EntryChunkBytes.to_int64() {
              break
            } else {
              continue
            }
          NeedMoreInput =>
            if self.input_pos >= self.input_buf.length() &&
              self.offset >= entry.compressed {
              if produced == 0 && consumed == 0 {
                done = true
                break
              }
              if produced_total >= EntryChunkBytes.to_int64() {
                break
              }
              continue
            } else if self.input_pos >= self.input_buf.length() &&
              produced_total > 0L {
              break
            } else if self.input_pos >= self.input_buf.length() {
              continue
            } else {
              break
            }
          Done => {
            done = true
            break
          }
        }
      }
      done
    }
    None => {
      if self.offset >= entry.compressed {
        self.finish_stream(entry)
        return (b"", true)
      }
      let length = (entry.compressed - self.offset)
        .min(EntryChunkBytes.to_int64())
        .to_int()
      // Perform host range read BEFORE mutating any stream state so retries are clean.
      let input = self.archive.source.read(entry.payload + self.offset, length)
      let final_chunk = self.offset + length.to_int64() == entry.compressed
      let owned = input.to_owned()
      if self.crc_valid {
        self.crc = crc32_update(self.crc, owned)
      }
      parts.push(owned)
      produced_total = owned.length().to_int64()
      self.offset += length.to_int64()
      compressed_read = length.to_int64()
      final_chunk
    }
  }
  self.decoded_offset = start_decoded + produced_total
  let prev_max = self.archive.max_decoded.get(self.name).unwrap_or(0L)
  let reread = if start_decoded < prev_max {
    (self.decoded_offset.min(prev_max) - start_decoded).max(0L)
  } else {
    0L
  }
  if self.decoded_offset > prev_max {
    self.archive.max_decoded[self.name] = self.decoded_offset
  }
  record_stream_io(compressed=compressed_read, inflated=produced_total, reread~)
  if finished {
    self.finish_stream(entry)
  }
  let output = join_bytes(parts)
  if self.inflater is Some(_) {
    measure_reader_payload(
      inflate=2 * output.length() + self.scratch.length() + 32768,
    )
  }
  (output, self.done)
}

///|
fn EntryStream::finish_stream(
  self : EntryStream,
  entry : Entry,
) -> Unit raise @failure.Failure {
  guard !self.done else { return }
  if self.started_at_zero || self.crc_valid {
    guard self.decoded_offset == entry.decoded && self.crc == entry.crc else {
      @failure.reject(
        "malformed-package",
        "Entry size or CRC mismatch",
        part=self.name,
      )
    }
    if self.started_at_zero {
      self.archive.verified_entries.insert(self.name)
    }
  } else if self.decoded_offset != entry.decoded {
    @failure.reject("malformed-package", "Entry size mismatch", part=self.name)
  }
  self.done = true
}

///|
fn join_bytes(parts : Array[Bytes]) -> Bytes {
  let total = parts.fold(init=0, (size, part) => size + part.length())
  if total == 0 {
    return b""
  }
  let out = FixedArray::make(total, b'\x00')
  let mut at = 0
  for part in parts {
    out.blit_from_bytesview(at, part)
    at += part.length()
  }
  Bytes::from_array(out)
}
