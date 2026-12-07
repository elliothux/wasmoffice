///|
#export_name("open_text")
pub fn open_text(text : String) -> @text.Session {
  @text.Session::new(text)
}

///|
#export_name("read_text")
pub fn read_text(session : @text.Session) -> String {
  session.content()
}

///|
#export_name("replace_text")
pub fn replace_text(
  session : @text.Session,
  start : Int32,
  end : Int32,
  replacement : String,
) -> Int32 {
  session.replace(start, end, replacement)
}

///|
#export_name("undo")
pub fn undo(session : @text.Session) -> Int32 {
  session.undo()
}

///|
#export_name("close")
pub fn close(session : @text.Session) -> Unit {
  session.close()
}
