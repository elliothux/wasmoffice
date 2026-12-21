///|
let data_handlers : Map[
  String,
  (Context, @model.Session, Json) -> Json raise @failure.Failure,
] = {
  "goalSeekXlsx": (_context, session, input) => {
    let command : @proto.GoalSeekXlsxRequest = @common.request(input)
    session.goal_seek(
      command.revision.value,
      command.sheet,
      command.targetCell,
      command.targetValue.value,
      command.variableCell,
    )
  },
  "beginGoalSeekXlsx": (context, session, input) => {
    let command : @proto.GoalSeekXlsxRequest = @common.request(input)
    context.goal_search = Some(
      session.begin_goal_seek(
        command.revision.value,
        command.sheet,
        command.targetCell,
        command.targetValue.value,
        command.variableCell,
      ),
    )
    Json::null()
  },
  "stepGoalSeekXlsx": (context, _session, _input) => {
    guard context.goal_search is Some(search) else {
      @failure.reject("invalid-operation", "No Goal Seek request is active")
    }
    Json(search.step())
  },
  "commitGoalSeekXlsx": (context, _session, _input) => {
    guard context.goal_search is Some(search) else {
      @failure.reject("invalid-operation", "No Goal Seek request is active")
    }
    context.goal_search = None
    search.commit()
  },
  "discardGoalSeekXlsx": (context, _session, _input) => {
    context.goal_search = None
    Json::null()
  },
  "setIterationXlsx": (_context, session, input) => {
    let command : @proto.SetIterationXlsxRequest = @common.request(input)
    session.set_iteration(
      command.revision.value,
      command.iterate,
      command.maxIterations.value,
      command.maxChange.value,
    )
  },
  "bindExternalWorkbookXlsx": (context, session, input) => {
    let command : @proto.BindExternalWorkbookXlsxRequest = @common.request(
      input,
    )
    let bytes = match command.bytes.value {
      Some(slot) =>
        Some(context.inputs.read(slot.slot, @model.ExternalWorkbookBytes))
      None => None
    }
    session.bind_external_workbook(command.revision.value, command.name, bytes)
  },
  "pivotsXlsx": (_context, session, input) => {
    let command : @proto.XlsxSheetRevisionRequest = @common.request(input)
    session.pivots(command.revision.value, command.sheet)
  },
  "slicersXlsx": (_context, session, input) => {
    let command : @proto.XlsxSheetRevisionRequest = @common.request(input)
    session.slicers(command.revision.value, command.sheet)
  },
  "timelinesXlsx": (_context, session, input) => {
    let command : @proto.XlsxSheetRevisionRequest = @common.request(input)
    session.timelines(command.revision.value, command.sheet)
  },
  "pivotPreviewXlsx": (_context, session, input) => {
    let command : @proto.PivotPreviewXlsxRequest = @common.request(input)
    let settings : PivotSettingsRequest = @common.request(command.settings)
    session.pivot_preview(
      command.revision.value,
      settings.value,
      part=command.part,
    )
  },
  "duplicatesXlsx": (_context, session, input) => {
    let command : @proto.XlsxDataPreviewRequest = @common.request(input)
    let settings : DuplicateSettingsInput = @common.request(command.settings)
    session.duplicates(command.revision.value, command.sheet, settings.value)
  },
  "textColumnsXlsx": (_context, session, input) => {
    let command : @proto.XlsxDataPreviewRequest = @common.request(input)
    let settings : TextColumnSettingsInput = @common.request(command.settings)
    session.text_columns(command.revision.value, command.sheet, settings.value)
  },
  "consolidationXlsx": (_context, session, input) => {
    let command : @proto.XlsxDataPreviewRequest = @common.request(input)
    let settings : ConsolidateSettingsInput = @common.request(command.settings)
    session.consolidation(command.revision.value, command.sheet, settings.value)
  },
  "subtotalsXlsx": (_context, session, input) => {
    let command : @proto.XlsxDataPreviewRequest = @common.request(input)
    let settings : SubtotalSettingsInput = @common.request(command.settings)
    session.subtotals(command.revision.value, command.sheet, settings.value)
  },
}
