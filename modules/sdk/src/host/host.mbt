///|
/// Host adapter for `wasmoffice/bridge` exposing the shared SDK cores alongside underlying models.
struct DocxHost {
  inner : @docx_core.DocxCore
}

///|
pub fn DocxHost::create(
  budget : @archive.Budget,
  probe : @layout.TextProbe,
) -> DocxHost raise @failure.Failure {
  { inner: @docx_core.DocxCore::create(native_budget=budget, probe~), }
}

///|
pub fn DocxHost::open(
  bytes : Bytes,
  budget : @archive.Budget,
  probe : @layout.TextProbe,
  password? : String,
) -> DocxHost raise @failure.Failure {
  {
    inner: @docx_core.DocxCore::open(
      bytes,
      native_budget=budget,
      password?,
      probe~,
    ),
  }
}

///|
pub fn DocxHost::from_model(
  session : @docx_model.Session,
  probe : @layout.TextProbe,
) -> DocxHost {
  { inner: @docx_core.DocxCore::from_model(session, probe), }
}

///|
pub fn DocxHost::model(
  self : DocxHost,
) -> @docx_model.Session raise @failure.Failure {
  self.inner.model()
}

///|
pub fn DocxHost::revision(self : DocxHost) -> Int32 raise @failure.Failure {
  self.inner.revision()
}

///|
pub fn DocxHost::query(self : DocxHost) -> Json raise @failure.Failure {
  self.inner.query()
}

///|
pub fn DocxHost::extract_text(self : DocxHost) -> String raise @failure.Failure {
  self.inner.extract_text()
}

///|
pub fn DocxHost::replace_all_text(
  self : DocxHost,
  query : String,
  replacement : String,
  match_case~ : Bool = true,
  whole_word~ : Bool = false,
  revision? : Int32,
) -> (Int32, Json) raise @failure.Failure {
  self.inner.replace_all_text(
    query,
    replacement,
    match_case~,
    whole_word~,
    revision?,
  )
}

///|
pub fn DocxHost::fill_template(
  self : DocxHost,
  entries : Array[(String, String)],
  revision? : Int32,
) -> (Int32, Json) raise @failure.Failure {
  self.inner.fill_template(entries, revision?)
}

///|
pub fn DocxHost::export_pdf(
  self : DocxHost,
  profile~ : Map[String, String] = Map([]),
  output_bytes? : Int32,
  images? : @layout.Images,
) -> Bytes raise @failure.Failure {
  match output_bytes {
    Some(limit) => self.inner.export_pdf(profile~, output_bytes=limit, images?)
    None => self.inner.export_pdf(profile~, images?)
  }
}

///|
pub fn DocxHost::undo(
  self : DocxHost,
  revision? : Int32,
) -> Json raise @failure.Failure {
  self.inner.undo(revision?)
}

///|
pub fn DocxHost::redo(
  self : DocxHost,
  revision? : Int32,
) -> Json raise @failure.Failure {
  self.inner.redo(revision?)
}

///|
pub fn DocxHost::close(self : DocxHost) -> Unit {
  self.inner.close()
}

///|
struct XlsxHost {
  inner : @xlsx_core.XlsxCore
}

///|
pub fn XlsxHost::create(
  budget : @archive.Budget,
  probe : @layout.TextProbe,
  date? : String,
  random_seed? : Bytes?,
) -> XlsxHost raise @failure.Failure {
  {
    inner: @xlsx_core.XlsxCore::create(
      native_budget=budget,
      date?,
      random_seed?,
      probe~,
    ),
  }
}

///|
pub fn XlsxHost::open(
  bytes : Bytes,
  budget : @archive.Budget,
  probe : @layout.TextProbe,
  date? : String,
  random_seed? : Bytes?,
) -> XlsxHost raise @failure.Failure {
  {
    inner: @xlsx_core.XlsxCore::open(
      bytes,
      native_budget=budget,
      date?,
      random_seed?,
      probe~,
    ),
  }
}

///|
pub fn XlsxHost::from_model(
  session : @xlsx_model.Session,
  probe : @layout.TextProbe,
) -> XlsxHost {
  { inner: @xlsx_core.XlsxCore::from_model(session, probe), }
}

///|
pub fn XlsxHost::model(
  self : XlsxHost,
) -> @xlsx_model.Session raise @failure.Failure {
  self.inner.model()
}

///|
pub fn XlsxHost::revision(self : XlsxHost) -> Int32 raise @failure.Failure {
  self.inner.revision()
}

///|
pub fn XlsxHost::query(
  self : XlsxHost,
  sheet? : String,
  range? : String,
) -> Json raise @failure.Failure {
  self.inner.query(sheet?, range?)
}

///|
pub fn XlsxHost::get_cell(
  self : XlsxHost,
  sheet : String,
  address : String,
) -> Json raise @failure.Failure {
  self.inner.get_cell(sheet, address)
}

///|
pub fn XlsxHost::set_cell(
  self : XlsxHost,
  sheet : String,
  address : String,
  value : String,
  literal~ : Bool = false,
  revision? : Int32,
) -> Json raise @failure.Failure {
  self.inner.set_cell(sheet, address, value, literal~, revision?)
}

///|
pub fn XlsxHost::set_formula(
  self : XlsxHost,
  sheet : String,
  address : String,
  formula : String,
  revision? : Int32,
) -> Json raise @failure.Failure {
  self.inner.set_formula(sheet, address, formula, revision?)
}

///|
pub fn XlsxHost::recalculate(
  self : XlsxHost,
  date? : String,
  revision? : Int32,
) -> Json raise @failure.Failure {
  self.inner.recalculate(date?, revision?)
}

///|
pub fn XlsxHost::export_pdf(
  self : XlsxHost,
  sheet? : String,
  profile~ : Map[String, String] = Map([]),
  output_bytes? : Int32,
  revision? : Int32,
  images? : @layout.Images,
) -> Bytes raise @failure.Failure {
  match output_bytes {
    Some(limit) =>
      self.inner.export_pdf(
        sheet?,
        profile~,
        output_bytes=limit,
        revision?,
        images?,
      )
    None => self.inner.export_pdf(sheet?, profile~, revision?, images?)
  }
}

///|
pub fn XlsxHost::undo(
  self : XlsxHost,
  redo~ : Bool = false,
  revision? : Int32,
) -> Json raise @failure.Failure {
  self.inner.undo(redo~, revision?)
}

///|
pub fn XlsxHost::redo(
  self : XlsxHost,
  revision? : Int32,
) -> Json raise @failure.Failure {
  self.inner.redo(revision?)
}

///|
pub fn XlsxHost::close(self : XlsxHost) -> Unit {
  self.inner.close()
}

///|
struct PptxHost {
  inner : @pptx_core.PptxCore
}

///|
pub fn PptxHost::create(
  budget : @archive.Budget,
  probe : @layout.TextProbe,
  date_time? : String,
) -> PptxHost raise @failure.Failure {
  {
    inner: @pptx_core.PptxCore::create(native_budget=budget, date_time?, probe~),
  }
}

///|
pub fn PptxHost::open(
  bytes : Bytes,
  budget : @archive.Budget,
  probe : @layout.TextProbe,
  date_time? : String,
) -> PptxHost raise @failure.Failure {
  {
    inner: @pptx_core.PptxCore::open(
      bytes,
      native_budget=budget,
      date_time?,
      probe~,
    ),
  }
}

///|
pub fn PptxHost::from_model(
  session : @pptx_model.Session,
  probe : @layout.TextProbe,
) -> PptxHost {
  { inner: @pptx_core.PptxCore::from_model(session, probe), }
}

///|
pub fn PptxHost::model(
  self : PptxHost,
) -> @pptx_model.Session raise @failure.Failure {
  self.inner.model()
}

///|
pub fn PptxHost::revision(self : PptxHost) -> Int32 raise @failure.Failure {
  self.inner.revision()
}

///|
pub fn PptxHost::query(self : PptxHost) -> Json raise @failure.Failure {
  self.inner.query()
}

///|
pub fn PptxHost::replace_all_text(
  self : PptxHost,
  text : String,
  replacement : String,
  slide? : String,
  match_case~ : Bool = true,
  whole_word~ : Bool = false,
  profile~ : Map[String, String] = Map([]),
  revision? : Int32,
) -> (Int32, Json) raise @failure.Failure {
  self.inner.replace_all_text(
    text,
    replacement,
    slide?,
    match_case~,
    whole_word~,
    profile~,
    revision?,
  )
}

///|
pub fn PptxHost::replace_image(
  self : PptxHost,
  slide : String,
  object : String,
  bytes : Bytes,
  revision? : Int32,
) -> Json raise @failure.Failure {
  self.inner.replace_image(slide, object, bytes, revision?)
}

///|
pub fn PptxHost::export_pdf(
  self : PptxHost,
  all~ : Bool = true,
  hidden~ : Bool = false,
  profile~ : Map[String, String] = Map([]),
  output_bytes? : Int32,
  revision? : Int32,
  paper? : @pptx_model.PrintPaper,
  images? : @layout.Images,
) -> Bytes raise @failure.Failure {
  match output_bytes {
    Some(limit) =>
      self.inner.export_pdf(
        all~,
        hidden~,
        profile~,
        output_bytes=limit,
        revision?,
        paper?,
        images?,
      )
    None =>
      self.inner.export_pdf(all~, hidden~, profile~, revision?, paper?, images?)
  }
}

///|
pub fn PptxHost::undo(
  self : PptxHost,
  redo~ : Bool = false,
  revision? : Int32,
) -> Json raise @failure.Failure {
  self.inner.undo(redo~, revision?)
}

///|
pub fn PptxHost::redo(
  self : PptxHost,
  revision? : Int32,
) -> Json raise @failure.Failure {
  self.inner.redo(revision?)
}

///|
pub fn PptxHost::prepare_pdf_image(
  self : PptxHost,
  key : (String, Bool),
  images : @layout.Images,
  output_limit : Int32,
) -> @pdf_model.PdfEncodedImage raise @failure.Failure {
  self.inner.prepare_pdf_image(key, images, output_limit)
}

///|
pub fn PptxHost::close(self : PptxHost) -> Unit {
  self.inner.close()
}

///|
struct PdfHost {
  inner : @pdf_core.PdfCore
}

///|
pub fn PdfHost::create(
  width : Double,
  height : Double,
  budget : @pdf_model.PdfBudget,
  probe : @layout.TextProbe,
) -> PdfHost raise @failure.Failure {
  {
    inner: @pdf_core.PdfCore::create(
      width~,
      height~,
      native_budget=budget,
      probe~,
    ),
  }
}

///|
pub fn PdfHost::open(
  bytes : Bytes,
  budget : @pdf_model.PdfBudget,
  probe : @layout.TextProbe,
  password? : String,
) -> PdfHost raise @failure.Failure {
  {
    inner: @pdf_core.PdfCore::open(
      bytes,
      native_budget=budget,
      password?,
      probe~,
    ),
  }
}

///|
pub fn PdfHost::from_model(
  session : @pdf_model.PdfSession,
  probe : @layout.TextProbe,
) -> PdfHost {
  { inner: @pdf_core.PdfCore::from_model(session, probe), }
}

///|
pub fn PdfHost::model(
  self : PdfHost,
) -> @pdf_model.PdfSession raise @failure.Failure {
  self.inner.model()
}

///|
pub fn PdfHost::revision(self : PdfHost) -> Int32 raise @failure.Failure {
  self.inner.revision()
}

///|
pub fn PdfHost::query(self : PdfHost) -> Json raise @failure.Failure {
  self.inner.query()
}

///|
pub fn PdfHost::extract_text(
  self : PdfHost,
  page? : Int32,
  page_id? : String,
  profile~ : Map[String, String] = Map([]),
  revision? : Int32,
) -> String raise @failure.Failure {
  self.inner.extract_text(page?, page_id?, profile~, revision?)
}

///|
pub fn PdfHost::search(
  self : PdfHost,
  query : String,
  page? : Int32,
  page_id? : String,
  match_case~ : Bool = true,
  profile~ : Map[String, String] = Map([]),
  revision? : Int32,
) -> Json raise @failure.Failure {
  self.inner.search(query, page?, page_id?, match_case~, profile~, revision?)
}

///|
pub fn PdfHost::rotate_pages(
  self : PdfHost,
  pages : Array[String],
  degrees : Int32,
  revision? : Int32,
) -> Json raise @failure.Failure {
  self.inner.rotate_pages(pages, degrees, revision?)
}

///|
pub fn PdfHost::rotate_page_refs(
  self : PdfHost,
  refs : Array[Json],
  degrees : Int32,
  revision? : Int32,
) -> Json raise @failure.Failure {
  self.inner.rotate_page_refs(refs, degrees, revision?)
}

///|
pub fn PdfHost::undo(
  self : PdfHost,
  redo~ : Bool = false,
  revision? : Int32,
) -> Json raise @failure.Failure {
  self.inner.undo(redo~, revision?)
}

///|
pub fn PdfHost::redo(
  self : PdfHost,
  revision? : Int32,
) -> Json raise @failure.Failure {
  self.inner.redo(revision?)
}

///|
pub fn PdfHost::clear_extract_progress(self : PdfHost) -> Unit {
  self.inner.clear_extract_progress()
}

///|
pub fn PdfHost::close(self : PdfHost) -> Unit {
  self.inner.close()
}
