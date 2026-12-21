///|
/// Opaque typed PDF session; internal format ASTs are never exposed.
struct PdfSession {
  inner : @core.PdfCore
}

///|
pub fn PdfSession::create(
  width~ : Double = 612.0,
  height~ : Double = 792.0,
  budget? : @proto.PdfBudget,
) -> PdfSession raise @failure.Failure {
  { inner: @core.PdfCore::create(width~, height~, budget?), }
}

///|
pub fn PdfSession::open(
  bytes : Bytes,
  budget? : @proto.PdfBudget,
  password? : String,
) -> PdfSession raise @failure.Failure {
  { inner: @core.PdfCore::open(bytes, budget?, password?), }
}

///|
pub fn PdfSession::add_font(
  self : PdfSession,
  bytes : Bytes,
  identity : String,
) -> Int32 raise @failure.Failure {
  self.inner.add_font(bytes, identity)
}

///|
pub fn PdfSession::revision(self : PdfSession) -> Int32 raise @failure.Failure {
  self.inner.revision()
}

///|
pub fn PdfSession::query(self : PdfSession) -> Json raise @failure.Failure {
  self.inner.query()
}

///|
pub fn PdfSession::pages(self : PdfSession) -> Json raise @failure.Failure {
  self.inner.pages()
}

///|
pub fn PdfSession::extract_text(
  self : PdfSession,
  page? : Int32,
  page_id? : String,
  profile~ : Map[String, String] = Map([]),
) -> String raise @failure.Failure {
  self.inner.extract_text(page?, page_id?, profile~)
}

///|
pub fn PdfSession::search(
  self : PdfSession,
  query : String,
  page? : Int32,
  page_id? : String,
  match_case~ : Bool = true,
  profile~ : Map[String, String] = Map([]),
) -> Json raise @failure.Failure {
  self.inner.search(query, page?, page_id?, match_case~, profile~)
}

///|
pub fn PdfSession::rotate_pages(
  self : PdfSession,
  pages : Array[String],
  degrees : Int32,
) -> Json raise @failure.Failure {
  self.inner.rotate_pages(pages, degrees)
}

///|
pub fn PdfSession::rotate_page_refs(
  self : PdfSession,
  refs : Array[Json],
  degrees : Int32,
) -> Json raise @failure.Failure {
  self.inner.rotate_page_refs(refs, degrees)
}

///|
pub fn PdfSession::undo(
  self : PdfSession,
  redo~ : Bool = false,
) -> Json raise @failure.Failure {
  self.inner.undo(redo~)
}

///|
pub fn PdfSession::redo(self : PdfSession) -> Json raise @failure.Failure {
  self.inner.redo()
}

///|
pub fn PdfSession::save(self : PdfSession) -> Bytes raise @failure.Failure {
  self.inner.save()
}

///|
pub fn PdfSession::close(self : PdfSession) -> Unit {
  self.inner.close()
}
