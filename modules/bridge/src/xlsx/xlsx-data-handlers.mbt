///|
#derive(@json.FromJson)
priv struct SheetRevisionRequest {
  revision : @common.RequestInt
  sheet : String
}

///|
#derive(@json.FromJson)
priv struct DataRequest[T] {
  revision : @common.RequestInt
  sheet : String
  settings : T
}

///|
#derive(@json.FromJson)
priv struct PivotPreviewRequest {
  revision : @common.RequestInt
  settings : PivotSettingsRequest
  part : String?
}

///|
#derive(@json.FromJson)
priv struct GoalSeekRequest {
  revision : @common.RequestInt
  sheet : String
  targetCell : String
  targetValue : @common.RequestNumber
  variableCell : String
}

///|
#derive(@json.FromJson)
priv struct IterationRequest {
  revision : @common.RequestInt
  iterate : Bool
  maxIterations : @common.RequestInt
  maxChange : @common.RequestNumber
}

///|
#derive(@json.FromJson)
priv struct ExternalWorkbookRequest {
  revision : @common.RequestInt
  name : String
  bytes : @common.RequiredNullable[@common.RequestInt]
}

///|
let data_handlers : Map[
  String,
  (Context, @model.Session, Json) -> Json raise @failure.Failure,
] = {
  "goalSeekXlsx": (_context, session, input) => {
    let command : GoalSeekRequest = @common.request(input)
    session.goal_seek(
      command.revision.value,
      command.sheet,
      command.targetCell,
      command.targetValue.value,
      command.variableCell,
    )
  },
  "beginGoalSeekXlsx": (context, session, input) => {
    let command : GoalSeekRequest = @common.request(input)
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
    let command : IterationRequest = @common.request(input)
    session.set_iteration(
      command.revision.value,
      command.iterate,
      command.maxIterations.value,
      command.maxChange.value,
    )
  },
  "bindExternalWorkbookXlsx": (context, session, input) => {
    let command : ExternalWorkbookRequest = @common.request(input)
    let bytes = match command.bytes.value {
      Some(slot) =>
        Some(context.inputs.read(slot, @model.ExternalWorkbookBytes))
      None => None
    }
    session.bind_external_workbook(command.revision.value, command.name, bytes)
  },
  "pivotsXlsx": (_context, session, input) => {
    let command : SheetRevisionRequest = @common.request(input)
    session.pivots(command.revision.value, command.sheet)
  },
  "slicersXlsx": (_context, session, input) => {
    let command : SheetRevisionRequest = @common.request(input)
    session.slicers(command.revision.value, command.sheet)
  },
  "timelinesXlsx": (_context, session, input) => {
    let command : SheetRevisionRequest = @common.request(input)
    session.timelines(command.revision.value, command.sheet)
  },
  "pivotPreviewXlsx": (_context, session, input) => {
    let command : PivotPreviewRequest = @common.request(input)
    session.pivot_preview(
      command.revision.value,
      command.settings.value,
      part=command.part,
    )
  },
  "duplicatesXlsx": (_context, session, input) => {
    let command : DataRequest[DuplicateSettingsInput] = @common.request(input)
    session.duplicates(
      command.revision.value,
      command.sheet,
      command.settings.value,
    )
  },
  "textColumnsXlsx": (_context, session, input) => {
    let command : DataRequest[TextColumnSettingsInput] = @common.request(input)
    session.text_columns(
      command.revision.value,
      command.sheet,
      command.settings.value,
    )
  },
  "consolidationXlsx": (_context, session, input) => {
    let command : DataRequest[ConsolidateSettingsInput] = @common.request(input)
    session.consolidation(
      command.revision.value,
      command.sheet,
      command.settings.value,
    )
  },
  "subtotalsXlsx": (_context, session, input) => {
    let command : DataRequest[SubtotalSettingsInput] = @common.request(input)
    session.subtotals(
      command.revision.value,
      command.sheet,
      command.settings.value,
    )
  },
}
