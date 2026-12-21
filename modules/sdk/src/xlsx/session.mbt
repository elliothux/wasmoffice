///|
/// Opaque typed XLSX session; internal format ASTs are never exposed.
struct XlsxSession {
  inner : @core.XlsxCore
}

///|
pub fn XlsxSession::create(
  budget? : @proto.ArchiveBudget,
  date? : String,
) -> XlsxSession raise @failure.Failure {
  { inner: @core.XlsxCore::create(budget?, date?), }
}

///|
pub fn XlsxSession::open(
  bytes : Bytes,
  budget? : @proto.ArchiveBudget,
  date? : String,
) -> XlsxSession raise @failure.Failure {
  { inner: @core.XlsxCore::open(bytes, budget?, date?), }
}

///|
pub fn XlsxSession::add_font(
  self : XlsxSession,
  bytes : Bytes,
  identity : String,
) -> Int32 raise @failure.Failure {
  self.inner.add_font(bytes, identity)
}

///|
pub fn XlsxSession::revision(
  self : XlsxSession,
) -> Int32 raise @failure.Failure {
  self.inner.revision()
}

///|
pub fn XlsxSession::query(
  self : XlsxSession,
  sheet? : String,
  range? : String,
) -> Json raise @failure.Failure {
  self.inner.query(sheet?, range?)
}

///|
pub fn XlsxSession::sheets(self : XlsxSession) -> Json raise @failure.Failure {
  self.inner.sheets()
}

///|
pub fn XlsxSession::get_cell(
  self : XlsxSession,
  sheet : String,
  address : String,
) -> Json raise @failure.Failure {
  self.inner.get_cell(sheet, address)
}

///|
/// Write a cell value. `literal` defaults to `false` (formula parsing enabled); Node's `Xlsx.setCell` intentionally passes `literal=true` for string inputs.
pub fn XlsxSession::set_cell(
  self : XlsxSession,
  sheet : String,
  address : String,
  value : String,
  literal~ : Bool = false,
) -> Json raise @failure.Failure {
  self.inner.set_cell(sheet, address, value, literal~)
}

///|
pub fn XlsxSession::set_formula(
  self : XlsxSession,
  sheet : String,
  address : String,
  formula : String,
) -> Json raise @failure.Failure {
  self.inner.set_formula(sheet, address, formula)
}

///|
pub fn XlsxSession::replace_cell(
  self : XlsxSession,
  sheet : String,
  address : String,
  value : String,
  literal~ : Bool = false,
) -> Json raise @failure.Failure {
  self.inner.replace_cell(sheet, address, value, literal~)
}

///|
pub fn XlsxSession::recalculate(
  self : XlsxSession,
  date? : String,
) -> Json raise @failure.Failure {
  self.inner.recalculate(date?)
}

///|
pub fn XlsxSession::export_pdf(
  self : XlsxSession,
  sheet? : String,
  profile~ : Map[String, String] = Map([]),
  output_bytes? : Int32,
) -> Bytes raise @failure.Failure {
  match output_bytes {
    Some(limit) => self.inner.export_pdf(sheet?, profile~, output_bytes=limit)
    None => self.inner.export_pdf(sheet?, profile~)
  }
}

///|
pub fn XlsxSession::undo(
  self : XlsxSession,
  redo~ : Bool = false,
) -> Json raise @failure.Failure {
  self.inner.undo(redo~)
}

///|
pub fn XlsxSession::redo(self : XlsxSession) -> Json raise @failure.Failure {
  self.inner.redo()
}

///|
pub fn XlsxSession::save(self : XlsxSession) -> Bytes raise @failure.Failure {
  self.inner.save()
}

///|
pub fn XlsxSession::close(self : XlsxSession) -> Unit {
  self.inner.close()
}
