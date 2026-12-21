///|
/// Opaque typed PPTX session; internal format ASTs are never exposed.
struct PptxSession {
  inner : @core.PptxCore
}

///|
pub fn PptxSession::create(
  budget? : @proto.ArchiveBudget,
) -> PptxSession raise @failure.Failure {
  { inner: @core.PptxCore::create(budget?), }
}

///|
pub fn PptxSession::open(
  bytes : Bytes,
  budget? : @proto.ArchiveBudget,
) -> PptxSession raise @failure.Failure {
  { inner: @core.PptxCore::open(bytes, budget?), }
}

///|
pub fn PptxSession::add_font(
  self : PptxSession,
  bytes : Bytes,
  identity : String,
) -> Int32 raise @failure.Failure {
  self.inner.add_font(bytes, identity)
}

///|
pub fn PptxSession::revision(
  self : PptxSession,
) -> Int32 raise @failure.Failure {
  self.inner.revision()
}

///|
pub fn PptxSession::query(self : PptxSession) -> Json raise @failure.Failure {
  self.inner.query()
}

///|
pub fn PptxSession::slides(self : PptxSession) -> Json raise @failure.Failure {
  self.inner.slides()
}

///|
pub fn PptxSession::add_slide(
  self : PptxSession,
) -> Json raise @failure.Failure {
  self.inner.add_slide()
}

///|
pub fn PptxSession::replace_all_text(
  self : PptxSession,
  text : String,
  replacement : String,
  slide? : String,
  match_case~ : Bool = true,
  whole_word~ : Bool = false,
  profile~ : Map[String, String] = Map([]),
) -> (Int32, Json) raise @failure.Failure {
  self.inner.replace_all_text(
    text,
    replacement,
    slide?,
    match_case~,
    whole_word~,
    profile~,
  )
}

///|
pub fn PptxSession::replace_image(
  self : PptxSession,
  slide : String,
  object : String,
  bytes : Bytes,
) -> Json raise @failure.Failure {
  self.inner.replace_image(slide, object, bytes)
}

///|
pub fn PptxSession::export_pdf(
  self : PptxSession,
  all~ : Bool = true,
  hidden~ : Bool = false,
  profile~ : Map[String, String] = Map([]),
  output_bytes? : Int32,
) -> Bytes raise @failure.Failure {
  match output_bytes {
    Some(limit) =>
      self.inner.export_pdf(all~, hidden~, profile~, output_bytes=limit)
    None => self.inner.export_pdf(all~, hidden~, profile~)
  }
}

///|
pub fn PptxSession::undo(
  self : PptxSession,
  redo~ : Bool = false,
) -> Json raise @failure.Failure {
  self.inner.undo(redo~)
}

///|
pub fn PptxSession::redo(self : PptxSession) -> Json raise @failure.Failure {
  self.inner.redo()
}

///|
pub fn PptxSession::save(self : PptxSession) -> Bytes raise @failure.Failure {
  self.inner.save()
}

///|
pub fn PptxSession::close(self : PptxSession) -> Unit {
  self.inner.close()
}
