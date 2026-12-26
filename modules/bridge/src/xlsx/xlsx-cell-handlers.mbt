///|
let cell_handlers : Map[
  String,
  (Context, @model.Session, Json) -> Json raise @failure.Failure,
] = {
  "queryXlsx": (_context, session, input) => {
    if input is { "sheet": Null, .. } || input is { "range": Null, .. } {
      @failure.reject(
        "invalid-operation", "Worksheet and range must be strings",
      )
    }
    let command : @proto.QueryXlsxRequest = @common.request(input)
    session.query(sheet=command.sheet, range=command.range)
  },
  "selectXlsx": (_context, session, input) => {
    let command : @proto.SelectXlsxRequest = @common.request(input)
    session.select(
      command.revision.value,
      command.sheet,
      command.range,
      extend_selection=command.extend_flag.unwrap_or(false),
      append_selection=command.append_flag.unwrap_or(false),
      exact_areas?=command.exactAreas,
      exact_anchor?=command.exactAnchor,
      exact_focus?=command.exactFocus,
      exact_endpoints?=command.exactEndpoints.map(items => {
        items.map(item => (item.anchor, item.focus))
      }),
    )
  },
  "replaceXlsx": (_context, session, input) => {
    guard input is { "values": raw_values, .. } else {
      @failure.reject(
        "invalid-operation", "Explicit rectangular values are required",
      )
    }
    let values = xlsx_replacement_values(raw_values)
    let command : @proto.ReplaceXlsxRequest = @common.request(input)
    if command.rich is Some(rich) {
      guard values is [[text]] else {
        @failure.reject("invalid-operation", "Rich text requires one cell")
      }
      return session.edit_rich_text(
        command.revision.value,
        command.sheet,
        command.range,
        text,
        rich.start.value,
        rich.end.value,
        rich.patch.map(xlsx_cell_format),
        accept_warnings=command.acceptWarnings,
        date=command.date,
      )
    }
    session.replace(
      command.revision.value,
      command.sheet,
      command.range,
      values,
      literal=command.literal,
      accept_warnings=command.acceptWarnings,
      date=command.date,
      replay_udf_inputs=xlsx_udf_replay_entries(command.replayUdfInputs),
    )
  },
  "getXlsxCell": (context, _session, input) => {
    let command : @proto.GetXlsxCellRequest = @common.request(input)
    guard context.xlsx is Some(host) else {
      @failure.reject("session-required", "Open an XLSX workbook first")
    }
    host.get_cell(command.sheet, command.address)
  },
  "setXlsxCell": (context, _session, input) => {
    let command : @proto.SetXlsxCellRequest = @common.request(input)
    guard context.xlsx is Some(host) else {
      @failure.reject("session-required", "Open an XLSX workbook first")
    }
    host.set_cell(
      command.sheet,
      command.address,
      command.value,
      literal=command.literal,
      revision=command.revision.value,
    )
  },
  "setXlsxFormula": (context, _session, input) => {
    let command : @proto.SetXlsxFormulaRequest = @common.request(input)
    guard context.xlsx is Some(host) else {
      @failure.reject("session-required", "Open an XLSX workbook first")
    }
    host.set_formula(
      command.sheet,
      command.address,
      command.formula,
      revision=command.revision.value,
    )
  },
  "recalculateXlsx": (context, session, input) => {
    let command : @proto.RecalculateXlsxRequest = @common.request(input)
    guard context.xlsx is Some(host) else {
      @failure.reject("session-required", "Open an XLSX workbook first")
    }
    if session.has_registered_udfs() || command.replayUdfInputs is Some(_) {
      session.recalculate(
        command.revision.value,
        date=command.date,
        replay_udf_inputs=xlsx_udf_replay_entries(command.replayUdfInputs),
      )
    } else {
      host.recalculate(date?=command.date, revision=command.revision.value)
    }
  },
  "undoXlsx": (context, _session, input) => {
    let revision = @common.request_revision(input)
    guard context.xlsx is Some(host) else {
      @failure.reject("session-required", "Open an XLSX workbook first")
    }
    host.undo(revision~)
  },
  "redoXlsx": (context, _session, input) => {
    let revision = @common.request_revision(input)
    guard context.xlsx is Some(host) else {
      @failure.reject("session-required", "Open an XLSX workbook first")
    }
    host.redo(revision~)
  },
  "saveXlsx": (context, session, _input) => {
    "bytes": context.output.add(session.save()),
  },
  "selectionXlsx": (_context, session, input) => {
    let command : @common.LayoutIdRequest = @common.request(input)
    Json(session.selection_geometry(command.layoutId.value))
  },
  "formulaAssistXlsx": (_context, session, input) => {
    let command : @proto.FormulaAssistXlsxRequest = @common.request(input)
    let layout = command.layoutId.map(value => value.value)
    session.formula_assistance(
      command.revision.value,
      command.sheet,
      command.source,
      command.caret.value,
      layout?,
    )
  },
  "numberFormatSamplesXlsx": (_context, session, input) => {
    let command : @proto.NumberFormatSamplesXlsxRequest = @common.request(input)
    Json(session.number_format_samples(command.formats))
  },
  "fillPreviewXlsx": (_context, session, input) => {
    let command : @proto.FillPreviewXlsxRequest = @common.request(input)
    let target : FillTargetRequest = @common.request(command.target)
    Json(
      session.fill_preview(
        command.layoutId.value,
        target.target,
        ctrl=target.ctrl,
      ),
    )
  },
  "viewportXlsx": (context, session, input) => {
    if input is { "screenScale": Null, .. } {
      @failure.reject("invalid-operation", "Screen scale must be numeric")
    }
    let command : @proto.ViewportXlsxRequest = @common.request(input)
    session.viewport(
      command.sheet,
      command.scrollX.value,
      command.scrollY.value,
      command.width.value,
      command.height.value,
      context.probe,
      command.profile.value,
      reveal=command.reveal,
      images=context.images,
      slicer_hover=xlsx_slicer_hover(input),
      editing_shape_text=command.editingShapeText,
      screen_scale=command.screenScale.map(value => value.value),
      save_scene=bytes => context.output.add(bytes),
      compact_cells=command.compactCells.unwrap_or(false),
      split_scroll=command.splitScroll.map(split => {
        (split.rightScroll.value, split.bottomScroll.value, split.activePane)
      }),
    )
  },
  "hitXlsx": (_context, session, input) => {
    let command : @proto.HitXlsxRequest = @common.request(input)
    {
      "address": session.hit(
        command.layoutId.value,
        command.x.value,
        command.y.value,
      ),
    }
  },
  "navigateXlsx": (_context, session, input) => {
    let command : @proto.NavigateXlsxRequest = @common.request(input)
    session.navigate(
      command.revision.value,
      command.direction,
      command.extend_flag,
    )
  },
  "copyXlsx": (_context, session, input) => {
    let revision = @common.request_revision(input)
    { "text": session.copy(revision) }
  },
  "captureXlsxCells": (_context, session, input) => {
    let revision = @common.request_revision(input)
    Json(session.capture_cells(revision))
  },
  "pasteXlsxCells": (_context, session, input) => {
    let command : @proto.PasteXlsxCellsRequest = @common.request(input)
    session.paste_cells(
      command.revision.value,
      xlsx_copied_cells(command.copied),
      command.mode,
      transpose=command.transpose,
      accept_warnings=command.acceptWarnings,
    )
  },
  "pasteXlsx": (_context, session, input) => {
    let command : @proto.PasteXlsxRequest = @common.request(input)
    session.paste(
      command.revision.value,
      command.text,
      accept_warnings=command.acceptWarnings,
    )
  },
  "clearXlsx": (_context, session, input) => {
    let command : @proto.ClearXlsxRequest = @common.request(input)
    session.clear(command.revision.value, mode=command.mode)
  },
  "exportXlsxCsv": (context, session, input) => {
    let command : @proto.ExportXlsxCsvRequest = @common.request(input)
    {
      "bytes": context.output.add(
        session.export_csv(command.revision.value, selection=command.selection),
      ),
    }
  },
  "findXlsx": (_context, session, input) => {
    let command : @proto.FindXlsxRequest = @common.request(input)
    session.find(
      command.revision.value,
      command.sheet,
      command.text,
      find_options(command.options),
    )
  },
  "replaceXlsxMatches": (_context, session, input) => {
    let command : @proto.ReplaceXlsxMatchesRequest = @common.request(input)
    session.replace_matches(
      command.revision.value,
      command.sheet,
      command.text,
      find_options(command.options),
      command.replacement,
      command.index.bind(value => value.value).map(value => value.value),
    )
  },
  "autoFitXlsx": (context, session, input) => {
    let command : @proto.AutoFitXlsxRequest = @common.request(input)
    guard command.axis == "rows" || command.axis == "columns" else {
      @failure.reject("invalid-operation", "Invalid automatic fitting axis")
    }
    session.auto_fit(
      command.revision.value,
      command.sheet,
      command.first.value,
      command.last.value,
      context.probe,
      command.profile.value,
      rows=command.axis == "rows",
    )
  },
  "captureXlsxFormat": (_context, session, input) => {
    let revision = @common.request_revision(input)
    session.capture_format(revision)
  },
  "applyXlsxFormat": (_context, session, input) => {
    let command : @proto.ApplyXlsxFormatRequest = @common.request(input)
    let (pattern, merges) = xlsx_copied_format(command.format)
    session.apply_format(command.revision.value, pattern, merges)
  },
  "formatXlsxCells": (_context, session, input) => {
    let command : @proto.FormatXlsxCellsRequest = @common.request(input)
    session.format_cells(
      command.revision.value,
      xlsx_cell_format(command.patch),
    )
  },
}
