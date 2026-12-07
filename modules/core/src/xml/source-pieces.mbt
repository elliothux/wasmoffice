///|
priv struct SourcePiece {
  start : Int32
  text : StringView
}

///|
priv struct SourcePieces {
  pieces : Array[SourcePiece]
  mut length : Int32
  mut flat : String?
}

///|
fn SourcePieces::append(self : SourcePieces, text : StringView) -> Unit {
  if !text.is_empty() {
    self.pieces.push({ start: self.length, text, })
    self.length += text.length()
  }
}

///|
fn SourcePieces::at(self : SourcePieces, offset : Int32) -> Int32 {
  let mut low = 0
  let mut high = self.pieces.length()
  while low < high {
    let mid = (low + high) / 2
    let piece = self.pieces[mid]
    if piece.start + piece.text.length() <= offset {
      low = mid + 1
    } else {
      high = mid
    }
  }
  low
}

///|
fn SourcePieces::each_range(
  self : SourcePieces,
  start : Int32,
  end : Int32,
  add : (StringView) -> Unit,
) -> Unit {
  for i in self.at(start)..<self.pieces.length() {
    let piece = self.pieces[i]
    if piece.start >= end {
      break
    }
    add(piece.text[(start - piece.start).max(0):end - piece.start])
  }
}

///|
fn SourcePieces::source(self : SourcePieces) -> String {
  self.flat.unwrap_or_else(() => {
    let output = StringBuilder()
    for piece in self.pieces {
      output.write_view(piece.text)
    }
    let source = output.to_string()
    self.flat = Some(source)
    source
  })
}

///|
/// Read a source range without serializing the rest of the part.
/// ```mbt check
/// test "XML source views read a range without serializing the part" {
///   let xml = @xml.Document::parse(b"<r>ABC</r>", "part.xml", 8, 32)
///   assert_eq(xml.source_view(3, 6), "ABC")
/// }
/// ```
pub fn Document::source_view(
  self : Document,
  start : Int32,
  end : Int32,
) -> StringView {
  guard self.source_pieces is Some(source) else {
    return self.source[start:end]
  }
  if source.flat is Some(flat) {
    return flat[start:end]
  }
  if source.pieces.get(source.at(start)) is Some(piece) &&
    end <= piece.start + piece.text.length() {
    return piece.text[start - piece.start:end - piece.start]
  }
  let output = StringBuilder()
  source.each_range(start, end, text => output.write_view(text))
  let text = output.to_string()
  text[:]
}

///|
fn Document::valid_source_boundary(self : Document, offset : Int32) -> Bool {
  guard self.source_pieces is Some(source) else {
    return self.source.get_view(start=offset, end=offset) is Some(_)
  }
  if source.pieces.get(source.at(offset)) is Some(piece) {
    let offset = offset - piece.start
    piece.text.get_view(start=offset, end=offset) is Some(_)
  } else {
    offset == source.length
  }
}

///|
fn Document::append_source(
  self : Document,
  start : Int32,
  end : Int32,
  add : (StringView) -> Unit,
) -> Unit {
  if self.source_pieces is Some(source) && source.flat is None {
    source.each_range(start, end, add)
  } else {
    add(self.source_view(start, end))
  }
}

///|
fn Document::source_length(self : Document) -> Int32 {
  self.source_pieces
  .map(source => source.length)
  .unwrap_or(self.source.length())
}
