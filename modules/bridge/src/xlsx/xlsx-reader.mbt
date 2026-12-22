///|
priv struct XlsxRange {
  size : Int64
  budget : @archive.Budget
  date : String?
  seed : Bytes
  ranges : @common.RangeInput
  mut reader : @archive.Reader?
  mut archive : @archive.Package?
  mut session : @model.Session?
}

///|
fn XlsxRange::new(
  size : Int64,
  budget : @archive.Budget,
  date : String?,
  seed : Bytes,
) -> XlsxRange {
  {
    size,
    budget,
    date,
    seed,
    ranges: @common.RangeInput::new(),
    reader: None,
    archive: None,
    session: None,
  }
}

///|
fn XlsxRange::close(self : XlsxRange) -> Unit {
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
fn XlsxRange::index(self : XlsxRange) -> @model.Session raise @failure.Failure {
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
  let session = @model.Session::open_indexed(
    opc,
    self.budget,
    date=self.date,
    random_seed=Some(self.seed),
  )
  self.session = Some(session)
  self.ranges.clear()
  session
}

///|
fn Context::start_xlsx_reader(
  self : Context,
  input : Json,
) -> Json raise @failure.Failure {
  xlsx_open_request(self, input)
  guard self.ranged is None else {
    @failure.reject("invalid-operation", "XLSX source reader is already open")
  }
  let command : @proto.StartXlsxReaderRequest = @common.request(input)
  let seed = self.inputs.read(command.randomSeed.slot, 32)
  self.ranged = Some(
    XlsxRange::new(
      command.size.value,
      @common.archive_budget_value(command.budget),
      command.date,
      seed,
    ),
  )
  Json::null()
}

///|
fn Context::index_xlsx_reader(self : Context) -> Json raise @failure.Failure {
  guard self.xlsx is None && self.ranged is Some(ranged) else {
    @failure.reject("invalid-operation", "XLSX source reader is unavailable")
  }
  let session = ranged.index() catch {
    @failure.Failure(..) as error => {
      ranged.ranges.require_ranges()
      raise error
    }
  }
  ranged.ranges.require_ranges()
  {
    "readiness": "index",
    "indexedRows": session.indexed_row_count(),
    "complete": session.row_blocks_complete(),
  }
}

///|
fn Context::target_xlsx_reader(
  self : Context,
  input : Json,
) -> Json raise @failure.Failure {
  guard self.xlsx is None && self.ranged is Some(ranged) else {
    @failure.reject("invalid-operation", "XLSX source reader is unavailable")
  }
  let command : @common.TargetReaderRequest = @common.request(input)
  let row = match command.row {
    Some(row) => row.value
    None => 32
  }
  let result = try {
    let session = ranged.index()
    session.pump_rows(Some(row))
    session.query()
  } catch {
    @failure.Failure(..) as error => {
      ranged.ranges.require_ranges()
      raise error
    }
  }
  ranged.ranges.require_ranges()
  self.xlsx = ranged.session.map(session => {
    @sdk_host.XlsxHost::from_model(session, self.probe)
  })
  ranged.session = None
  ranged.ranges.clear()
  result
}

///|
fn Context::begin_xlsx_stream(
  self : Context,
  input : Json,
) -> Json raise @failure.Failure {
  guard self.xlsx is Some(host) else {
    @failure.reject("invalid-operation", "Open an XLSX workbook first")
  }
  let revision = @common.request_revision(input)
  guard revision == host.model().current_revision() else {
    @failure.reject("stale-revision", "Workbook changed before streaming save")
  }
  if self.stream is Some(writer) {
    writer.cancel()
    self.stream = None
  }
  let writer = host.model().start_stream_save() catch {
      @failure.Failure(..) as error => {
        if self.ranged is Some(ranged) {
          ranged.ranges.require_ranges()
        }
        raise error
      }
    }
  if self.ranged is Some(ranged) {
    ranged.ranges.clear()
  }
  self.stream = Some(writer)
  { "started": true }
}

///|
fn Context::pull_xlsx_stream(self : Context) -> Json raise @failure.Failure {
  guard self.stream is Some(writer) else {
    @failure.reject("invalid-operation", "No streaming XLSX save")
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
    if self.ranged is Some(ranged) {
      ranged.ranges.clear()
    }
  }
  ToJson::to_json(chunk)
}

///|
fn Context::cancel_xlsx_stream(self : Context) -> Json {
  if self.stream is Some(writer) {
    writer.cancel()
  }
  self.stream = None
  if self.ranged is Some(ranged) {
    ranged.ranges.clear()
  }
  Json::null()
}
