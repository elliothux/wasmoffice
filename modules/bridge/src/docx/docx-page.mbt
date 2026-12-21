///|
#derive(@json.FromJson)
priv struct CaptionCommandRequest {
  revision : @common.RequestInt
  caption : CaptionInput
  profile : @common.RequestProfile
}

///|
priv struct CaptionInput {
  value : @proto.DocxCaptionInput
}

///|
impl @json.FromJson for CaptionInput with fn from_json(input, path) {
  guard input is Object(fields) &&
    fields.length() >= 3 &&
    fields.length() <= 5 &&
    fields
    .keys()
    .all(key => ["label", "text", "position", "format", "chapter"].contains(key)) else {
    raise @json.JsonDecodeError((path, "Invalid caption fields"))
  }
  guard !(input is { "format": Null, .. }) else {
    raise @json.JsonDecodeError(
      (path.add_key("format"), "Invalid caption format"),
    )
  }
  if fields.get("chapter") is Some(chapter) {
    guard chapter is Object(fields) && fields.length() == 2 else {
      raise @json.JsonDecodeError(
        (path.add_key("chapter"), "Invalid caption chapter fields"),
      )
    }
  }
  { value: @json.from_json(input, path~), }
}

///|
#derive(@json.FromJson)
priv struct SetRunningAreaRequest {
  revision : @common.RequestInt
  section : @common.RequestInt
  kind : String
  variant : String
  content : RunningContentRequest
  distance : @common.RequestNumber
  profile : @common.RequestProfile
}

///|
let page_handlers : Map[
  String,
  (Context, @model.Session, Json) -> Json raise @failure.Failure,
] = {
  "docxSources": (_context, session, request) => {
    let revision = @common.request_revision(request)
    session.bibliography_sources(revision)
  },
  "docxIndexes": (_context, session, request) => {
    let revision = @common.request_revision(request)
    session.indexes(revision)
  },
  "docxTableOfContents": (_context, session, request) => {
    let revision = @common.request_revision(request)
    session.table_of_contents(revision)
  },
  "documentProtection": (_context, session, request) => {
    let revision = @common.request_revision(request)
    session.document_protection(revision)
  },
  "bodyPageField": (_context, session, request) => {
    let command : @proto.RevisionSelectionRequest = @common.request(request)
    session.body_page_field(
      command.revision.value,
      selection_value(command.selection),
    )
  },
  "runningArea": (_context, session, request) => {
    let command : @proto.DocxRunningAreaRequest = @common.request(request)
    session.running_area(
      command.revision.value,
      command.section.value,
      command.kind,
      command.variant,
    )
  },
  "pageSetup": (_context, session, request) => {
    let command : @proto.DocxPageSectionRequest = @common.request(request)
    session.page_setup(command.revision.value, section=command.section.value)
  },
  "setCoverPage": (self, session, request) => {
    if request is { "cover": cover, .. } {
      guard cover is Null || (cover is Object(fields) && fields.length() == 2) else {
        @failure.reject("invalid-operation", "Invalid cover page fields")
      }
    }
    let command : @proto.SetCoverPageRequest = @common.request(request)
    let revision = command.revision.value
    let result = session.set_cover_page(
      revision,
      command.cover.value.map(cover => cover.title),
      command.cover.value.map(cover => cover.subtitle).unwrap_or(""),
      probe=self.probe,
      profile=command.profile.value,
      images=self.images,
    )
    self.clear_edit_layout(result, previous=revision)
  },
  "setDocumentProtection": (self, session, request) => {
    let command : @proto.SetDocumentProtectionRequest = @common.request(request)
    let revision = command.revision.value
    let result = {
      let salt = self.inputs.read(command.passwordSalt.slot, 24) catch {
        _ =>
          @failure.reject(
            "invalid-operation", "Invalid document protection salt",
          )
      }
      session.set_document_protection(
        revision,
        command.enabled,
        command.password,
        salt,
      )
    }
    self.clear_edit_layout(result, previous=revision)
  },
  "editDocxTableOfContents": (self, session, request) => {
    let command : @proto.DocxReferenceEditRequest = @common.request(request)
    let revision = command.revision.value
    let change = command.change
    let result = {
      guard change is Object(fields) && fields.length() == 2 else {
        @failure.reject(
          "invalid-operation", "Invalid table of contents command",
        )
      }
      let edit = match change {
        { "action": String("insert"), "levels": value, .. } => {
          let levels : @common.RequestInt = @common.request(value)
          @model.TocEdit::InsertToc(levels.value)
        }
        { "action": String("insertCaptions"), "sequence": String(sequence), .. } =>
          @model.TocEdit::InsertCaptionToc(sequence)
        {
          "action": String("update" | "delete" as action),
          "paragraph": value,
          ..
        } => {
          let paragraph : @common.RequestInt = @common.request(value)
          if action == "update" {
            @model.TocEdit::UpdateToc(paragraph.value)
          } else {
            @model.TocEdit::DeleteToc(paragraph.value)
          }
        }
        _ =>
          @failure.reject(
            "invalid-operation", "Invalid table of contents fields",
          )
      }
      session.edit_table_of_contents(
        revision,
        edit,
        probe=self.probe,
        profile=command.profile.value,
        images=self.images,
      )
    }
    self.clear_edit_layout(result, previous=revision)
  },
  "editDocxBibliography": (self, session, request) => {
    let command : @proto.DocxReferenceEditRequest = @common.request(request)
    let revision = command.revision.value
    let change = command.change
    let result = {
      guard change is Object(fields) && fields.length() == 2 else {
        @failure.reject("invalid-operation", "Invalid bibliography command")
      }
      let edit = match change {
        { "action": String("insert"), "title": String(title), .. } =>
          @model.BibliographyFieldEdit::InsertBibliography(title)
        {
          "action": String("update" | "delete" as action),
          "paragraph": value,
          ..
        } => {
          let paragraph : @common.RequestInt = @common.request(value)
          if action == "update" {
            @model.BibliographyFieldEdit::UpdateBibliography(paragraph.value)
          } else {
            @model.BibliographyFieldEdit::DeleteBibliography(paragraph.value)
          }
        }
        _ => @failure.reject("invalid-operation", "Invalid bibliography fields")
      }
      session.edit_bibliography(
        revision,
        edit,
        probe=self.probe,
        profile=command.profile.value,
        images=self.images,
      )
    }
    self.clear_edit_layout(result, previous=revision)
  },
  "editDocxCitation": (self, session, request) => {
    let command : @proto.DocxReferenceEditRequest = @common.request(request)
    let revision = command.revision.value
    let change = command.change
    let result = {
      guard change is Object(fields) else {
        @failure.reject("invalid-operation", "Invalid citation command")
      }
      match (change, fields.length()) {
        ({ "action": String("insert"), "tag": String(tag), .. }, 2) =>
          session.insert_citation(
            revision,
            tag,
            probe=self.probe,
            profile=command.profile.value,
            images=self.images,
          )
        ({ "action": String("update"), .. }, 1) =>
          session.update_citations(
            revision,
            probe=self.probe,
            profile=command.profile.value,
            images=self.images,
          )
        _ => @failure.reject("invalid-operation", "Invalid citation fields")
      }
    }
    self.clear_edit_layout(result, previous=revision)
  },
  "editDocxSource": (self, session, request) => {
    let command : @proto.DocxRevisionChangeRequest = @common.request(request)
    let revision = command.revision.value
    let change = command.change
    let result = {
      guard change is Object(fields) && fields.length() == 2 else {
        @failure.reject("invalid-operation", "Invalid source command")
      }
      let edit = match change {
        { "action": String("delete"), "tag": String(tag), .. } =>
          @model.BibliographyEdit::DeleteSource(tag)
        {
          "action": String("create" | "update" as action),
          "source": Object(data) as value,
          ..
        } if data.length() == 7 => {
          let source : @model.BibliographySource = @common.request(value)
          if action == "create" {
            @model.BibliographyEdit::CreateSource(source)
          } else {
            @model.BibliographyEdit::UpdateSource(source)
          }
        }
        _ => @failure.reject("invalid-operation", "Invalid source fields")
      }
      session.edit_bibliography_source(revision, edit)
    }
    self.clear_edit_layout(result, previous=revision)
  },
  "editDocxIndex": (self, session, request) => {
    let command : @proto.DocxReferenceEditRequest = @common.request(request)
    let revision = command.revision.value
    let change = command.change
    let result = {
      guard change is Object(fields) else {
        @failure.reject("invalid-operation", "Invalid index command")
      }
      let edit = match (change, fields.length()) {
        ({ "action": String("mark"), "label": String(label), .. }, 2) =>
          @model.IndexEdit::MarkIndexEntry(label)
        (
          {
            "action": String("updateEntry"),
            "id": value,
            "label": String(label),
            ..
          },
          3,
        ) => {
          let id : @common.RequestInt = @common.request(value)
          @model.IndexEdit::UpdateIndexEntry(id.value, label)
        }
        ({ "action": String("deleteEntry"), "id": value, .. }, 2) => {
          let id : @common.RequestInt = @common.request(value)
          @model.IndexEdit::DeleteIndexEntry(id.value)
        }
        ({ "action": String("insert"), .. }, 1) => @model.IndexEdit::InsertIndex
        (
          {
            "action": String("update" | "delete" as action),
            "paragraph": value,
            ..
          },
          2,
        ) => {
          let paragraph : @common.RequestInt = @common.request(value)
          if action == "update" {
            @model.IndexEdit::UpdateIndex(paragraph.value)
          } else {
            @model.IndexEdit::DeleteIndex(paragraph.value)
          }
        }
        _ =>
          @failure.reject("invalid-operation", "Invalid index command fields")
      }
      session.edit_index(
        revision,
        edit,
        probe=self.probe,
        profile=command.profile.value,
        images=self.images,
      )
    }
    self.clear_edit_layout(result, previous=revision)
  },
  "insertDocxCaption": (self, session, request) => {
    let command : CaptionCommandRequest = @common.request(request)
    let revision = command.revision.value
    let input = command.caption.value
    let result = {
      guard ["before", "after"].contains(input.position) else {
        @failure.reject("invalid-operation", "Invalid caption position")
      }
      let (chapterLevel, separator) = if input.chapter is Some(chapter) {
        let level = chapter.level.value
        guard level >= 1 && level <= 9 else {
          @failure.reject("invalid-operation", "Invalid caption chapter level")
        }
        (level, chapter.separator)
      } else {
        (0, "-")
      }
      session.insert_caption(
        revision,
        input.label,
        input.text,
        input.position == "before",
        input.format.unwrap_or(""),
        probe=self.probe,
        profile=command.profile.value,
        images=self.images,
        chapterLevel~,
        separator~,
      )
    }
    self.clear_edit_layout(result, previous=revision)
  },
  "insertSectionBreak": (self, session, request) => {
    let command : @proto.InsertSectionBreakRequest = @common.request(request)
    let revision = command.revision.value
    let result = session.insert_section_break(
      revision,
      command.kind,
      probe=self.probe,
      profile=command.profile.value,
      images=self.images,
    )
    self.clear_edit_layout(result, previous=revision)
  },
  "insertBodyPageField": (context, session, request) => {
    context.edit_page_field(session, request, false)
  },
  "editBodyPageField": (context, session, request) => {
    context.edit_page_field(session, request, true)
  },
  "updateBodyPageFields": (self, session, request) => {
    let command : @proto.DocxPageProfileRequest = @common.request(request)
    let revision = command.revision.value
    let result = session.update_body_page_fields(
      revision,
      probe=self.probe,
      profile=command.profile.value,
      images=self.images,
    )
    self.clear_edit_layout(result, previous=revision)
  },
  "setPageColumns": (self, session, request) => {
    if request is { "columns": columns, .. } && !(columns is Null) {
      check_page_columns_fields(columns)
    }
    let command : @proto.SetPageColumnsRequest = @common.request(request)
    let revision = command.revision.value
    let result = session.set_page_columns(
      revision,
      command.section.value,
      command.columns.value.map(page_columns_value),
      probe=self.probe,
      profile=command.profile.value,
      images=self.images,
    )
    self.clear_edit_layout(result, previous=revision)
  },
  "setPageNumbering": (self, session, request) => {
    if request is { "numbering": numbering, .. } {
      guard numbering is Null ||
        (numbering is Object(fields) && fields.length() == 2) else {
        @failure.reject("invalid-operation", "Invalid page numbering")
      }
    }
    let command : @proto.SetPageNumberingRequest = @common.request(request)
    let revision = command.revision.value
    let result = session.set_page_numbering(
      revision,
      command.section.value,
      command.numbering.value.map(page_numbering_value),
      probe=self.probe,
      profile=command.profile.value,
      images=self.images,
    )
    self.clear_edit_layout(result, previous=revision)
  },
  "setRunningLink": (self, session, request) => {
    let command : @proto.SetRunningLinkRequest = @common.request(request)
    let revision = command.revision.value
    let result = session.set_running_link(
      revision,
      command.section.value,
      command.kind,
      command.variant,
      command.linked,
      probe=self.probe,
      profile=command.profile.value,
      images=self.images,
    )
    self.clear_edit_layout(result, previous=revision)
  },
  "setRunningOptions": (self, session, request) => {
    let command : @proto.SetRunningOptionsRequest = @common.request(request)
    let revision = command.revision.value
    let result = session.set_running_options(
      revision,
      command.section.value,
      command.first,
      command.even,
      probe=self.probe,
      profile=command.profile.value,
      images=self.images,
    )
    self.clear_edit_layout(result, previous=revision)
  },
  "setRunningArea": (self, session, request) => {
    let command : SetRunningAreaRequest = @common.request(request)
    let revision = command.revision.value
    let result = session.set_running_area(
      revision,
      command.section.value,
      command.kind,
      command.variant,
      command.content.value,
      command.distance.value,
      probe=self.probe,
      profile=command.profile.value,
      images=self.images,
    )
    self.clear_edit_layout(result, previous=revision)
  },
  "setPageSetup": (self, session, request) => {
    let page_fields = if request is { "page": Object(fields) as page, .. } {
      check_page_setup_fields(page)
      fields
    } else {
      @failure.reject("invalid-operation", "Invalid page setup fields")
    }
    let command : @proto.SetPageSetupRequest = @common.request(request)
    let revision = command.revision.value
    let page = command.page
    let result = session.set_page_setup(
      revision,
      page.section.value,
      {
        width: page.width.value,
        height: page.height.value,
        top: page.top.value,
        right: page.right.value,
        bottom: page.bottom.value,
        left: page.left.value,
      },
      orientation=page.orientation,
      startType=page.startType,
      footnotesAt=page.footnotesAt,
      lineNumbering?=page_line_numbering(page_fields.get("lineNumbering")),
      documentGrid?=page_document_grid(page_fields.get("documentGrid")),
    )
    self.clear_edit_layout(result, previous=revision)
  },
  "setPageBackground": (self, session, request) => {
    let command : @proto.SetPageBackgroundRequest = @common.request(request)
    let revision = command.revision.value
    let result = session.set_page_background(revision, command.color.value)
    self.clear_edit_layout(result, previous=revision)
  },
  "watermark": (_context, session, request) => {
    let command : @proto.DocxPageSectionRequest = @common.request(request)
    session.watermark(command.revision.value, command.section.value)
  },
  "setWatermark": (self, session, request) => {
    let command : @proto.SetWatermarkRequest = @common.request(request)
    let revision = command.revision.value
    let result = session.set_watermark(
      revision,
      command.section.value,
      watermark_value(self.inputs, command.value),
      probe=self.probe,
      profile=command.profile.value,
      images=self.images,
    )
    self.clear_edit_layout(result, previous=revision)
  },
  "setPageBorders": (self, session, request) => {
    if request is { "borders": borders, .. } && !(borders is Null) {
      check_page_border_fields(borders)
    }
    let command : @proto.SetPageBordersRequest = @common.request(request)
    let revision = command.revision.value
    let result = session.set_page_borders(
      revision,
      command.section.value,
      command.borders.value.map(page_borders_value),
    )
    self.clear_edit_layout(result, previous=revision)
  },
}
