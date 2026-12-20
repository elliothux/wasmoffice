///|
priv struct XlsxRange {
  size : Int64
  budget : @archive.Budget
  date : String?
  seed : Bytes
  ranges : @common.RangeInput
  mut reader : @archive.Reader?
  mut archive : @archive.Package?
  mut opc : @opc.Package?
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
    opc: None,
    session: None,
  }
}

///|
fn XlsxRange::close(self : XlsxRange) -> Unit {
  if self.session is Some(session) {
    session.close()
  } else if self.opc is Some(opc) {
    opc.close()
  } else if self.archive is Some(archive) {
    archive.close()
  }
  self.reader = None
  self.archive = None
  self.opc = None
  self.session = None
  self.ranges.clear()
}

///|
fn XlsxRange::open_opc(self : XlsxRange) -> @opc.Package raise @failure.Failure {
  if self.opc is Some(opc) {
    return opc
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
  self.opc = Some(opc)
  opc
}

///|
fn XlsxRange::index(self : XlsxRange) -> @model.Session raise @failure.Failure {
  if self.session is Some(session) {
    return session
  }
  let opc = self.open_opc()
  self.opc = None
  let session = @model.Session::open_indexed(
    opc,
    self.budget,
    date=self.date,
    random_seed=Some(self.seed),
  ) catch {
    @failure.Failure(..) as error => {
      self.ranges.require_ranges()
      raise error
    }
  }
  self.session = Some(session)
  self.ranges.clear()
  session
}

///|
#derive(@json.FromJson)
priv struct XlsxReaderRequest {
  size : @common.RequestInt64
}

///|
#derive(@json.FromJson)
priv struct XlsxTargetRequest {
  row : @common.RequestInt?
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
  let command : OpenRequest = @common.request(input)
  let source : XlsxReaderRequest = @common.request(input)
  let seed = self.inputs.read(command.randomSeed, 32)
  self.ranged = Some(
    XlsxRange::new(source.size.value, command.budget.value, command.date, seed),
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
  let command : XlsxTargetRequest = @common.request(input)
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
  self.xlsx = ranged.session
  ranged.session = None
  ranged.ranges.clear()
  result
}

///|
fn Context::begin_xlsx_stream(self : Context) -> Json raise @failure.Failure {
  guard self.xlsx is Some(session) else {
    @failure.reject("invalid-operation", "Open an XLSX workbook first")
  }
  if self.stream is Some(writer) {
    writer.cancel()
    self.stream = None
  }
  self.stream = Some(session.start_stream_save())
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
  }
  ToJson::to_json(chunk)
}

///|
fn Context::cancel_xlsx_stream(self : Context) -> Json {
  if self.stream is Some(writer) {
    writer.cancel()
  }
  self.stream = None
  Json::null()
}
