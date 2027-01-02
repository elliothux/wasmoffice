///|
/// Thin native ABI shell delegating straight to `wasmoffice/sdk/wire/docx`.

///|
pub struct DocxSlot {
  inner : @wire_docx.DocxSlot
}

///|
pub fn DocxSlot::new() -> DocxSlot {
  { inner: @wire_docx.DocxSlot::new(copy_target_id="native-output"), }
}

///|
pub fn DocxSlot::close(self : DocxSlot) -> Unit {
  self.inner.close()
}

///|
pub fn DocxSlot::take_latest_output(self : DocxSlot) -> Bytes? {
  self.inner.take_latest_output()
}

///|
pub fn DocxSlot::dispatch(
  self : DocxSlot,
  cmd : String,
  obj : Map[String, Json],
  inputs : @wire_common.InputList,
  cancels : @wire_common.CancelRegistry,
) -> String {
  self.inner.dispatch(cmd, obj, inputs, cancels)
}
