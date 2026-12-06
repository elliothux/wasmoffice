///|
/// Recalculate workbook formulas and chart caches as one undoable edit.
pub fn Session::recalculate(
  self : Session,
  revision : Int32,
  date~ : String? = None,
) -> Json raise @failure.Failure {
  self.with_command_date(revision, date, () => {
    guard self.read_only.is_empty() else {
      @failure.reject("protected-content", self.read_only)
    }
    let sheets = self.sheets.copy()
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
