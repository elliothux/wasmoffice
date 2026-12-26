///|
priv struct CellEditPlan {
  sheets : Array[Sheet]
  calculation : Calculation
  styles : Array[CellStyle]
  parts : Map[String, @xml.Document]
  created_parts : Map[String, @xml.Document]
  edits : Array[(String, @xml.Edit)]
  changed : Array[(Int32, Range)]
}

///|
fn Session::prepare_cells(
  self : Session,
  updates : Map[Int32, Map[String, CellContent]],
  styles~ : Map[Int32, Map[String, Int32]] = Map([]),
  merges~ : Map[Int32, Array[Range]] = Map([]),
  accept_warnings~ : Bool = false,
  formatting~ : StyleEdit? = None,
  preserve_values~ : Bool = false,
  validate_values~ : Bool = true,
  force_calculation~ : Bool = false,
  fragments~ : Map[Int32, Map[String, String]] = Map([]),
) -> CellEditPlan raise @failure.Failure {
  guard self.read_only.is_empty() else {
    @failure.reject("protected-content", self.read_only)
  }
  let candidate = self.sheets.copy()
  let edits = formatting.map(plan => plan.edits.copy()).unwrap_or([])
  let cell_styles = formatting.map(plan => plan.styles).unwrap_or(self.styles)
  let changed : Array[(Int32, Range)] = []
  let indices = updates.keys().to_array()
  let targets : Map[Int32, Array[String]] = Map([])
  indices.sort()
  for index in indices {
    let current = self.sheets[index]
    let values = updates[index]
    for key in values.keys() {
      let reason = self.cell_edit_reason(current, Address::parse(key))
      guard reason.is_empty() ||
        (
          reason == rich_cell_reason &&
          fragments
          .get(index)
          .map(cells => cells.contains(key))
          .unwrap_or(false)
        ) else {
        @failure.reject("protected-content", reason)
      }
    }
    targets[index] = values.keys().to_array()
    current.expand_shared_updates(values)
    let (document, edit) = current.prepare(
      values,
      styles=styles.get(index).unwrap_or(Map([])),
      preserve_values~,
      fragments=fragments.get(index).unwrap_or(Map([])),
    )
    edits.push((current.id, edit))
    let document = if merges.get(index) is Some(ranges) &&
      ranges != current.merges {
      let (next, edit) = fill_merge_changes(document, ranges)
      edits.push((current.id, edit))
      next
    } else {
      document
    }
    candidate[index] = current.read_cell_updates(
      document,
      values,
      self.strings,
      cell_styles.length(),
      cells_only=styles.get(index) is None && merges.get(index) is None,
    )
    for key in values.keys() {
      let address = Address::parse(key)
      changed.push(
        (
          index,
          {
            top: address.row,
            bottom: address.row,
            left: address.column,
            right: address.column,
          },
        ),
      )
    }
  }
  let calculation = self.calculate(
    candidate,
    self.calculation,
    changed,
    self.workbook,
    force=force_calculation,
    reuse_graph=changed.all(pair => {
      let (index, range) = pair
      let key = Address::{ row: range.top, column: range.left, }.name()
      self.sheets[index].cells.get(key).bind(cell => cell.formula) ==
      candidate[index].cells.get(key).bind(cell => cell.formula)
    }),
  )
  if validate_values {
    self.validate_inputs(candidate, calculation, targets, accept_warnings)
  }
  edits.append(
    self.cache_edits(candidate, calculation, style_count=cell_styles.length()),
  )
  {
    sheets: candidate,
    calculation,
    edits,
    changed,
    styles: cell_styles,
    parts: formatting
    .map(plan => plan.parts)
    .unwrap_or_else(() => self.parts.copy()),
    created_parts: formatting.map(plan => plan.created_parts).unwrap_or(Map([])),
  }
}

///|
fn Session::commit_cells(
  self : Session,
  updates : Map[Int32, Map[String, CellContent]],
  selection : (String, Range),
  styles~ : Map[Int32, Map[String, Int32]] = Map([]),
  merges~ : Map[Int32, Array[Range]] = Map([]),
  accept_warnings~ : Bool = false,
  formatting~ : StyleEdit? = None,
  fit_default_columns~ : (Int32, Array[String])? = None,
  preserve_selection~ : Bool = false,
  fragments~ : Map[Int32, Map[String, String]] = Map([]),
  replay_udf_inputs~ : Array[UdfReplayEntry]? = None,
) -> Json raise @failure.Failure {
  guard self.read_only.is_empty() else {
    @failure.reject("protected-content", self.read_only)
  }
  if updates.is_empty() {
    return self.query()
  }
  if self.has_registered_udfs() || replay_udf_inputs is Some(_) {
    let (replay_active, replay_by_call_id, replay_by_cache_key) = udf_build_replay_maps(
      replay_udf_inputs,
      self.udf.policy.budgets,
    )
    let candidate = self.sheets.copy()
    let edits = formatting.map(plan => plan.edits.copy()).unwrap_or([])
    let cell_styles = formatting.map(plan => plan.styles).unwrap_or(self.styles)
    let changed : Array[(Int32, Range)] = []
    let indices = updates.keys().to_array()
    let targets : Map[Int32, Array[String]] = Map([])
    indices.sort()
    for index in indices {
      let current = self.sheets[index]
      let values = updates[index]
      for key in values.keys() {
        let reason = self.cell_edit_reason(current, Address::parse(key))
        guard reason.is_empty() ||
          (
            reason == rich_cell_reason &&
            fragments
            .get(index)
            .map(cells => cells.contains(key))
            .unwrap_or(false)
          ) else {
          @failure.reject("protected-content", reason)
        }
      }
      targets[index] = values.keys().to_array()
      current.expand_shared_updates(values)
      let (document, edit) = current.prepare(
        values,
        styles=styles.get(index).unwrap_or(Map([])),
        fragments=fragments.get(index).unwrap_or(Map([])),
      )
      edits.push((current.id, edit))
      let document = if merges.get(index) is Some(ranges) &&
        ranges != current.merges {
        let (next, edit) = fill_merge_changes(document, ranges)
        edits.push((current.id, edit))
        next
      } else {
        document
      }
      candidate[index] = current.read_cell_updates(
        document,
        values,
        self.strings,
        cell_styles.length(),
        cells_only=styles.get(index) is None && merges.get(index) is None,
      )
      for key in values.keys() {
        let address = Address::parse(key)
        changed.push((index, address.singleton()))
      }
    }
    self.udf.next_generation += 1
    let pending : PendingUdfCalculation = {
      session_id: self.udf.session_id,
      revision: self.revision,
      generation: self.udf.next_generation,
      round: 1,
      registry_epoch: self.udf.registry_epoch,
      policy_epoch: self.udf.policy_epoch,
      sheets: candidate,
      workbook: self.workbook,
      parts: formatting
      .map(plan => plan.parts)
      .unwrap_or_else(() => self.parts.copy()),
      created_parts: formatting
      .map(plan => plan.created_parts)
      .unwrap_or(Map([])),
      styles: cell_styles,
      base_edits: edits,
      changed,
      selection,
      targets,
      accept_warnings,
      validate_values: true,
      fit_default_columns,
      preserve_selection,
      cell_changes: if formatting is None &&
        styles.is_empty() &&
        merges.is_empty() {
        Some(changed)
      } else {
        None
      },
      recalculate: false,
      force: false,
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
  let plan = self.prepare_cells(
    updates,
    styles~,
    merges~,
    accept_warnings~,
    formatting~,
    fragments~,
  )
  self.commit(
    plan.sheets,
    self.workbook,
    plan.calculation,
    plan.edits,
    selection,
    parts=plan.parts,
    created_parts=plan.created_parts,
    fit_default_columns~,
    preserve_selection~,
    cell_changes=if formatting is None && styles.is_empty() && merges.is_empty() {
      Some(plan.changed)
    } else {
      None
    },
  )
  self.query()
}
