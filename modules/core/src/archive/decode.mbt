///|
const EntryChunkBytes : Int32 = 256 * 1024

///|
priv struct EntryInflater {
  inflater : @flate.Inflater
  scratch : FixedArray[Byte]
  mut written : Int32
}

///|
fn EntryInflater::new(decoded : Int32) -> EntryInflater {
  {
    inflater: @flate.Inflater(),
    scratch: FixedArray::make(decoded.min(EntryChunkBytes).max(1), b'\x00'),
    written: 0,
  }
}

///|
fn EntryInflater::consume(
  self : EntryInflater,
  input : BytesView,
  final_chunk : Bool,
  entry : Entry,
  ceiling : Int32,
  name : String,
  write : (FixedArray[Byte], Int32, Int32) -> Unit,
) -> Bool raise @failure.Failure {
  for consumed = 0 {
    let status = self.inflater.step_into(
      input[consumed:],
      self.scratch,
      end=final_chunk,
    ) catch {
      @flate.InflateError(_, message) =>
        @failure.reject("malformed-package", message, part=name)
    }
    let produced = self.inflater.last_produced()
    guard produced <= ceiling - self.written else {
      @failure.reject(
        "limit-exceeded",
        "Entry decode budget exceeded",
        part=name,
      )
    }
    guard produced.to_int64() <= entry.decoded - self.written.to_int64() else {
      @failure.reject(
        "malformed-package",
        "Entry size or CRC mismatch",
        part=name,
      )
    }
    write(self.scratch, self.written, produced)
    self.written += produced
    match status {
      @flate.Done => {
        guard self.written.to_int64() == entry.decoded else {
          @failure.reject(
            "malformed-package",
            "Entry size or CRC mismatch",
            part=name,
          )
        }
        return true
      }
      @flate.NeedMoreInput => return false
      @flate.NeedMoreOutput => continue consumed + self.inflater.last_consumed()
    }
  }
}

///|
fn Source::decode_entry(
  self : Source,
  entry : Entry,
  ceiling : Int64,
  name : String,
) -> Bytes raise @failure.Failure {
  guard entry.decoded <= 268435456L else {
    @failure.reject(
      "limit-exceeded",
      "Entry is larger than the in-memory read; use a range",
      part=name,
    )
  }
  let decoded = entry.decoded.to_int()
  let ceiling = ceiling.min(entry.decoded).to_int()
  if entry.compression == 0 {
    if decoded <= EntryChunkBytes {
      return self.read(entry.payload, decoded).to_owned()
    }
    // A ranged source may suspend on any chunk and retry this read from the
    // beginning. Assemble the entry only after every immutable view is ready.
    let chunks = Array::makei((decoded - 1) / EntryChunkBytes + 1, i => {
      let offset = i * EntryChunkBytes
      self.read(
        entry.payload + offset.to_int64(),
        (decoded - offset).min(EntryChunkBytes),
      )
    })
    let output = FixedArray::make(decoded, b'\x00')
    for i, chunk in chunks {
      output.blit_from_bytesview(i * EntryChunkBytes, chunk)
    }
    return output.unsafe_reinterpret_as_bytes()
  }
  let output = FixedArray::make(decoded, b'\x00')
  let inflater = EntryInflater::new(decoded)
  measure_reader_payload(inflate=decoded + inflater.scratch.length())
  for offset = 0L {
    let length = (entry.compressed - offset)
      .min(EntryChunkBytes.to_int64())
      .to_int()
    let input = self.read(entry.payload + offset, length)
    let final_chunk = offset + length.to_int64() == entry.compressed
    if inflater.consume(input, final_chunk, entry, ceiling, name, (
        scratch,
        written,
        produced,
      ) => scratch.blit_to(output, len=produced, dst_offset=written)) {
      return Bytes::from_array(output)
    }
    continue offset + length.to_int64()
  }
}

///|
priv struct EntryVerifier {
  crc : @checksum.Crc32
  inflater : EntryInflater?
  mut offset : Int64
}

///|
fn Writer::verify(
  self : Writer,
  checkpoint : () -> Unit,
) -> Unit raise @failure.Failure {
  let archive = self.archive
  while self.verify_index < self.originals.length() {
    let name = self.originals[self.verify_index]
    let entry = archive.index[name]
    let ceiling = archive.budget.entry_bytes.min(
      archive.budget.total_bytes - self.verified,
    )
    guard entry.decoded <= ceiling else {
      @failure.reject(
        "limit-exceeded",
        "Entry or cumulative decode budget exceeded",
        part=name,
      )
    }
    let verifier = self.verifier.unwrap_or_else(() => {
      let inflater = if entry.compression == 0 {
        None
      } else if entry.decoded <= 268435456L {
        Some(EntryInflater::new(entry.decoded.to_int()))
      } else {
        None
      }
      let verifier = { crc: @checksum.Crc32(), inflater, offset: 0L, }
      self.verifier = Some(verifier)
      verifier
    })
    if entry.compression != 0 && entry.decoded > 268435456L {
      @failure.reject(
        "limit-exceeded",
        "Deflated entry exceeds the in-memory inflate budget",
        part=name,
      )
    }
    verifier.finish(archive.source, entry, ceiling, name, checkpoint)
    self.verified += entry.decoded
    self.verify_index += 1
    self.verifier = None
  }
}

///|
fn EntryVerifier::finish(
  self : EntryVerifier,
  source : Source,
  entry : Entry,
  ceiling : Int64,
  name : String,
  checkpoint : () -> Unit,
) -> Unit raise @failure.Failure {
  let inflate_ceiling = ceiling.min(268435456L).to_int()
  for ;; {
    let length = (entry.compressed - self.offset)
      .min(EntryChunkBytes.to_int64())
      .to_int()
    let input = source.read(entry.payload + self.offset, length)
    let final_chunk = self.offset + length.to_int64() == entry.compressed
    let done = match self.inflater {
      Some(inflater) =>
        inflater.consume(input, final_chunk, entry, inflate_ceiling, name, (
          scratch,
          _,
          produced,
        ) => self.crc.update(Bytes::from_array(scratch[:produced])))
      None => {
        self.crc.update(input)
        final_chunk
      }
    }
    self.offset += length.to_int64()
    checkpoint()
    if done {
      break
    }
  }
  guard self.crc.finish() == entry.crc else {
    @failure.reject(
      "malformed-package",
      "Entry size or CRC mismatch",
      part=name,
    )
  }
}
