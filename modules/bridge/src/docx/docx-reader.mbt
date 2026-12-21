///|
priv struct DocxRange {
  size : Int64
  budget : @archive.Budget
  ranges : @common.RangeInput
  mut reader : @archive.Reader?
  mut archive : @archive.Package?
  mut session : @model.Session?
}

///|
fn DocxRange::new(size : Int64, budget : @archive.Budget) -> DocxRange {
  {
    size,
    budget,
    ranges: @common.RangeInput::new(),
    reader: None,
    archive: None,
    session: None,
  }
}

///|
fn DocxRange::close(self : DocxRange) -> Unit {
  if self.session is Some(session) {
    session.close()
  } else if self.archive is Some(archive) {
    archive.close()
  }
  self.reader = None
  self.archive = None
  self.session = None
  self.ranges.clear()
}

///|
fn DocxRange::index(self : DocxRange) -> @model.Session raise @failure.Failure {
  if self.session is Some(session) {
    return session
  }
  let archive = if self.archive is Some(archive) {
    archive
  } else {
    let reader = self.reader.unwrap_or_else(() => {
      let reader = @archive.Reader::open(
        self.size,
        (offset, length) => self.ranges.read(offset, length),
        self.budget,
      )
      self.reader = Some(reader)
      reader
    })
    let archive = reader.finish()
    self.reader = None
    self.archive = Some(archive)
    archive
  }
  let opc = @opc.Package::open_archive(archive, self.budget)
  self.archive = None
  let session = @model.Session::open_package(opc)
  self.session = Some(session)
  self.ranges.clear()
  session
}

///|
fn Context::start_docx_reader(
  self : Context,
  input : Json,
) -> Json raise @failure.Failure {
  ignore(self.require_unopened(input))
  guard self.ranged is None else {
    @failure.reject("invalid-operation", "DOCX source reader is already open")
  }
  let source : @common.StartReaderRequest = @common.request(input)
  self.ranged = Some(
    DocxRange::new(
      source.size.value,
      @common.archive_budget_value(source.budget),
    ),
  )
  Json::null()
}

///|
fn Context::index_docx_reader(self : Context) -> Json raise @failure.Failure {
  guard self.docx is None && self.ranged is Some(ranged) else {
    @failure.reject("invalid-operation", "DOCX source reader is unavailable")
  }
  let session = ranged.index() catch {
    @failure.Failure(..) as error => {
      ranged.ranges.require_ranges()
      raise error
    }
  }
  ranged.ranges.require_ranges()
  ignore(session)
  { "readiness": "index", "indexedRows": 0, "complete": true }
}

///|
fn Context::target_docx_reader(self : Context) -> Json raise @failure.Failure {
  guard self.docx is None && self.ranged is Some(ranged) else {
    @failure.reject("invalid-operation", "DOCX source reader is unavailable")
  }
  let result = try {
    let session = ranged.index()
    session.query()
  } catch {
    @failure.Failure(..) as error => {
      ranged.ranges.require_ranges()
      raise error
    }
  }
  ranged.ranges.require_ranges()
  self.docx = ranged.session.map(session => {
    @sdk_host.DocxHost::from_model(session, self.probe)
  })
  ranged.session = None
  ranged.ranges.clear()
  result
}

///|
fn Context::begin_docx_stream(self : Context) -> Json raise @failure.Failure {
  guard self.docx is Some(host) else {
    @failure.reject("invalid-operation", "Open a DOCX session first")
  }
  if self.stream is Some(writer) {
    writer.cancel()
    self.stream = None
  }
  self.stream = Some(host.model().start_stream_save())
  { "started": true }
}

///|
fn Context::pull_docx_stream(self : Context) -> Json raise @failure.Failure {
  guard self.stream is Some(writer) else {
    @failure.reject("invalid-operation", "No streaming DOCX save")
  }
  let chunk = @common.pull_stream_chunk(self.output, writer) catch {
    @failure.Failure(..) as error => {
      if self.ranged is Some(ranged) {
        ranged.ranges.require_ranges()
      }
      raise error
    }
  }
  if !chunk.more {
    self.stream = None
  }
  ToJson::to_json(chunk)
}

///|
fn Context::cancel_docx_stream(self : Context) -> Json {
  if self.stream is Some(writer) {
    writer.cancel()
  }
  self.stream = None
  Json::null()
}
