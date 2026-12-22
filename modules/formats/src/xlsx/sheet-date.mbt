///|
/// Uses the supplied calendar date for this and subsequent operations; failures restore it.
pub fn Session::edit_sheet(
  self : Session,
  revision : Int32,
  sheet : String,
  change : SheetEdit,
  date~ : String? = None,
) -> Json raise @failure.Failure {
  self.with_command_date(revision, date, () => {
    self.edit_sheet_current(revision, sheet, change)
  })
}

///|
fn Session::with_command_date(
  self : Session,
  revision : Int32,
  date : String?,
  action : () -> Json raise @failure.Failure,
  complete~ : Bool = true,
) -> Json raise @failure.Failure {
  self.check_revision(revision, complete~)
  let previous = self.calendar_date
  let previous_time = self.calendar_time
  if date is Some(date) {
    let (day, time) = workbook_clock(date)
    self.calendar_date = Some(day)
    self.calendar_time = time
  }
  errdefer {
    self.calendar_date = previous
    self.calendar_time = previous_time
  }
  let result = action()
  if self.calendar_date != previous || self.calendar_time != previous_time {
    self.grid = None
  }
  result
}

///|
fn workbook_clock(
  input : String,
) -> ((Int32, Int32, Int32), Double) raise @failure.Failure {
  if input.length() == 10 {
    return (filter_current_date(input), 0)
  }
  guard input.length() == 19 &&
    input[10] == 'T' &&
    input[13] == ':' &&
    input[16] == ':' &&
    date_integer(input[11:13].to_owned()) is Some(hour) &&
    date_integer(input[14:16].to_owned()) is Some(minute) &&
    date_integer(input[17:19].to_owned()) is Some(second) &&
    hour >= 0 &&
    hour < 24 &&
    minute >= 0 &&
    minute < 60 &&
    second >= 0 &&
    second < 60 else {
    @failure.reject(
      "invalid-operation", "Current date requires YYYY-MM-DD or YYYY-MM-DDTHH:mm:ss",
    )
  }
  let day = filter_current_date(input[:10].to_owned())
  (day, (hour * 3600 + minute * 60 + second).to_double() / 86400)
}
