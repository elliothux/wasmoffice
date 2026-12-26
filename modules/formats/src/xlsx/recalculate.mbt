///|
/// Recalculate workbook formulas and chart caches as one undoable edit, or suspend with `udf-required`.
pub fn Session::recalculate(
  self : Session,
  revision : Int32,
  date~ : String? = None,
  replay_udf_inputs~ : Array[UdfReplayEntry]? = None,
) -> Json raise @failure.Failure {
  self.with_command_date(revision, date, () => {
    guard self.read_only.is_empty() else {
      @failure.reject("protected-content", self.read_only)
    }
    let sheets = self.sheets.copy()
    if self.has_registered_udfs() || replay_udf_inputs is Some(_) {
      let (replay_active, replay_by_call_id, replay_by_cache_key) = udf_build_replay_maps(
        replay_udf_inputs,
        self.udf.policy.budgets,
      )
      self.udf.next_generation += 1
      let pending : PendingUdfCalculation = {
        session_id: self.udf.session_id,
        revision: self.revision,
        generation: self.udf.next_generation,
        round: 1,
        registry_epoch: self.udf.registry_epoch,
        policy_epoch: self.udf.policy_epoch,
        sheets,
        workbook: self.workbook,
        parts: self.parts.copy(),
        created_parts: Map([]),
        styles: self.styles,
        base_edits: [],
        changed: [],
        selection: self.selection,
        targets: Map([]),
        accept_warnings: false,
        validate_values: false,
        fit_default_columns: None,
        preserve_selection: false,
        cell_changes: None,
        recalculate: true,
        force: true,
        reuse_graph: false,
        calendar_date: self.calendar_date,
        calendar_time: self.calendar_time,
        replay_active,
        replay_by_call_id,
        replay_by_cache_key,
        resolved_calls: Map([]),
        expected_calls: Map([]),
      }
      return self.udf_execute_or_suspend(pending)
    }
    let calculation = self.calculate(
      sheets,
      self.calculation,
      [],
      self.workbook,
      force=true,
    )
    let edits = self.cache_edits(sheets, calculation)
    self.commit(
      sheets,
      self.workbook,
      calculation,
      edits,
      self.selection,
      recalculate=true,
    )
    self.query()
  })
}
