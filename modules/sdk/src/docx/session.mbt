///|
/// Opaque typed DOCX session; internal format ASTs are never exposed.
struct DocxSession {
  inner : @core.DocxCore
}

///|
pub fn DocxSession::create(
  budget? : @proto.ArchiveBudget,
) -> DocxSession raise @failure.Failure {
  { inner: @core.DocxCore::create(budget?), }
}

///|
pub fn DocxSession::open(
  bytes : Bytes,
  budget? : @proto.ArchiveBudget,
  password? : String,
) -> DocxSession raise @failure.Failure {
  { inner: @core.DocxCore::open(bytes, budget?, password?), }
}

///|
pub fn DocxSession::add_font(
  self : DocxSession,
  bytes : Bytes,
  identity : String,
) -> Int32 raise @failure.Failure {
  self.inner.add_font(bytes, identity)
}

///|
pub fn DocxSession::revision(
  self : DocxSession,
) -> Int32 raise @failure.Failure {
  self.inner.revision()
}

///|
pub fn DocxSession::query(self : DocxSession) -> Json raise @failure.Failure {
  self.inner.query()
}

///|
pub fn DocxSession::extract_text(
  self : DocxSession,
) -> String raise @failure.Failure {
  self.inner.extract_text()
}

///|
pub fn DocxSession::replace_range_at_start(
  self : DocxSession,
  text : String,
) -> Int32 raise @failure.Failure {
  self.inner.replace_range_at_start(text)
}

///|
pub fn DocxSession::replace_all_text(
  self : DocxSession,
  query : String,
  replacement : String,
  match_case~ : Bool = true,
  whole_word~ : Bool = false,
) -> (Int32, Json) raise @failure.Failure {
  self.inner.replace_all_text(query, replacement, match_case~, whole_word~)
}

///|
pub fn DocxSession::fill_template(
  self : DocxSession,
  entries : Array[(String, String)],
) -> (Int32, Json) raise @failure.Failure {
  self.inner.fill_template(entries)
}

///|
pub fn DocxSession::export_pdf(
  self : DocxSession,
  profile~ : Map[String, String] = Map([]),
  output_bytes? : Int32,
) -> Bytes raise @failure.Failure {
  match output_bytes {
    Some(limit) => self.inner.export_pdf(profile~, output_bytes=limit)
    None => self.inner.export_pdf(profile~)
  }
}

///|
pub fn DocxSession::undo(self : DocxSession) -> Int32 raise @failure.Failure {
  ignore(self.inner.undo())
  self.inner.revision()
}

///|
pub fn DocxSession::redo(self : DocxSession) -> Int32 raise @failure.Failure {
  ignore(self.inner.redo())
  self.inner.revision()
}

///|
pub fn DocxSession::save(self : DocxSession) -> Bytes raise @failure.Failure {
  self.inner.save()
}

///|
pub fn DocxSession::close(self : DocxSession) -> Unit {
  self.inner.close()
}
