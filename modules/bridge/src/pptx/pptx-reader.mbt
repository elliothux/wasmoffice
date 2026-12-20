///|
priv struct RangeInput {
  size : Int64
  budget : @archive.Budget
  date_time : String?
  ranges : @common.RangeInput
  mut reader : @archive.Reader?
  mut archive : @archive.Package?
  mut opc : @opc.Package?
  mut presentation : @model.PresentationReader?
  mut session : @model.Session?
  mut writer : (@model.PresentationWriter, Int32)?
  mut pdf_export : PdfExportState?
}

///|
priv struct PdfExportState {
  revision : Int32
  all : Bool
  hidden : Bool
  paper : @model.PrintPaper?
  output_limit : Int32
  document : @layout.PositionedDocument
  image_keys : Array[(String, Bool)]
  encoded : Map[(String, Bool), @pdf.PdfEncodedImage]
  mut encoded_bytes : Int32
  mut next_index : Int32
}

///|
fn RangeInput::new(
  size : Int64,
  budget : @archive.Budget,
  date_time : String?,
) -> RangeInput {
  {
    size,
    budget,
    date_time,
    ranges: @common.RangeInput::new(),
    reader: None,
    archive: None,
    opc: None,
    presentation: None,
    session: None,
    writer: None,
    pdf_export: None,
  }
}

///|
fn RangeInput::close(self : RangeInput) -> Unit {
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
  self.presentation = None
  self.session = None
  self.cancel()
}

///|
fn RangeInput::cancel(self : RangeInput) -> Unit {
  self.writer = None
  self.pdf_export = None
  self.ranges.clear()
}

///|
fn encode_pdf_export_images(
  state : PdfExportState,
  session : @model.Session,
  images : @layout.Images,
  checkpoint : () -> Unit,
) -> Unit raise @failure.Failure {
  while state.next_index < state.image_keys.length() {
    let key = state.image_keys[state.next_index]
    if !state.encoded.contains(key) {
      let source = match session.decode_image_for_export(key.0) {
        Some(image) => image
        None => images.get(key.0)
      }
      if source.rgba.is_empty() {
        @failure.reject(
          "missing-image",
          "PDF export requires image pixels",
          part=key.0,
        )
      }
      let encoded = @pdf.encode_image_for_pdf(
        source,
        state.output_limit,
        white_transparent_rgb=key.1,
      )
      guard state.encoded_bytes + encoded.encoded_bytes <= state.output_limit else {
        @failure.reject("limit-exceeded", "PDF images exceed output budget")
      }
      state.encoded[key] = encoded
      state.encoded_bytes += encoded.encoded_bytes
    }
    state.next_index += 1
    checkpoint()
  }
}

///|
fn Context::export_pptx_pdf(
  self : Context,
  session : @model.Session,
  command : PrintRequest,
  output_limit : Int32,
) -> Bytes raise @failure.Failure {
  let revision = command.revision.value
  let paper = command.print_paper()
  match self.ranged {
    Some(ranged) => {
      let state = match ranged.pdf_export {
        Some(state) if state.revision == revision &&
          state.all == command.all &&
          state.hidden == command.hidden &&
          state.paper == paper &&
          state.output_limit == output_limit => state
        _ => {
          let document = session.print_layout(
            revision,
            command.all,
            command.hidden,
            self.probe,
            command.profile.value,
            paper?,
          )
          let state : PdfExportState = {
            revision,
            all: command.all,
            hidden: command.hidden,
            paper,
            output_limit,
            document,
            image_keys: @pdf.collect_document_images(
              document,
              white_transparent_rgb=true,
            ),
            encoded: Map([]),
            encoded_bytes: 0,
            next_index: 0,
          }
          ranged.pdf_export = Some(state)
          ranged.ranges.clear()
          state
        }
      }
      encode_pdf_export_images(state, session, self.images, () => {
        ranged.ranges.clear()
      })
      let bytes = @pdf.write(
        state.document,
        self.probe,
        self.images,
        output_limit,
        white_transparent_rgb=true,
        encoded_images=state.encoded,
      )
      ranged.pdf_export = None
      bytes
    }
    None => {
      let document = session.print_layout(
        revision,
        command.all,
        command.hidden,
        self.probe,
        command.profile.value,
        paper?,
      )
      let state : PdfExportState = {
        revision,
        all: command.all,
        hidden: command.hidden,
        paper,
        output_limit,
        document,
        image_keys: @pdf.collect_document_images(
          document,
          white_transparent_rgb=true,
        ),
        encoded: Map([]),
        encoded_bytes: 0,
        next_index: 0,
      }
      encode_pdf_export_images(state, session, self.images, () => ())
      @pdf.write(
        state.document,
        self.probe,
        self.images,
        output_limit,
        white_transparent_rgb=true,
        encoded_images=state.encoded,
      )
    }
  }
}

///|
fn Context::begin_pptx_stream(
  self : Context,
  input : Json,
) -> Json raise @failure.Failure {
  guard self.pptx is Some(session) else {
    @failure.reject("session-required", "Open a PPTX presentation first")
  }
  let revision = @common.request_revision(input)
  if self.stream is Some(writer) {
    writer.cancel()
    self.stream = None
  }
  self.stream = Some(session.start_stream_save(revision))
  { "started": true }
}

///|
fn Context::pull_pptx_stream(self : Context) -> Json raise @failure.Failure {
  guard self.stream is Some(writer) else {
    @failure.reject("invalid-operation", "No streaming PPTX save")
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
fn Context::cancel_pptx_stream(self : Context) -> Json {
  if self.stream is Some(writer) {
    writer.cancel()
  }
  self.stream = None
  Json::null()
}

///|
fn RangeInput::save(
  self : RangeInput,
  session : @model.Session,
  revision : Int32,
) -> Bytes raise @failure.Failure {
  let writer = match self.writer {
    Some((writer, pending_revision)) => {
      guard pending_revision == revision else {
        @failure.reject("invalid-operation", "A PPTX save is in progress")
      }
      writer
    }
    None => {
      let writer = session.start_save(revision)
      self.writer = Some((writer, revision))
      self.ranges.clear()
      writer
    }
  }
  let bytes = writer.finish(() => self.ranges.clear())
  self.writer = None
  bytes
}

///|
#derive(@json.FromJson)
priv struct PptxReaderRequest {
  size : @common.RequestInt64
}

///|
fn Context::start_reader(
  self : Context,
  input : Json,
) -> Json raise @failure.Failure {
  let command = pptx_open_request(self, input)
  let source : PptxReaderRequest = @common.request(input)
  self.ranged = Some(
    RangeInput::new(source.size.value, command.budget.value, command.dateTime),
  )
  Json::null()
}

///|
fn Context::open_reader(self : Context) -> Json raise @failure.Failure {
  guard self.pptx is None && self.ranged is Some(ranged) else {
    @failure.reject("invalid-operation", "PPTX source reader is unavailable")
  }
  let result = try {
    let session = ranged.session.unwrap_or_else(() => {
      let session = ranged.open()
      ranged.session = Some(session)
      ranged.opc = None
      ranged.presentation = None
      ranged.ranges.clear()
      session
    })
    session.query()
  } catch {
    @failure.Failure(..) as error => {
      ranged.ranges.require_ranges()
      raise error
    }
  }
  ranged.ranges.require_ranges()
  self.pptx = ranged.session
  ranged.session = None
  ranged.ranges.clear()
  result
}

///|
fn RangeInput::open(self : RangeInput) -> @model.Session raise @failure.Failure {
  let opc = if self.opc is Some(opc) {
    opc
  } else {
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
      self.ranges.clear()
      archive
    }
    let opc = @opc.Package::open_archive(archive, self.budget)
    self.archive = None
    self.opc = Some(opc)
    self.ranges.clear()
    opc
  }
  let presentation = self.presentation.unwrap_or_else(() => {
    let presentation = @model.PresentationReader::open(
      opc,
      self.budget,
      date_time?=self.date_time,
    )
    self.presentation = Some(presentation)
    presentation
  })
  presentation.finish(checkpoint=() => {
    self.ranges.require_ranges()
    self.ranges.clear()
  })
}
