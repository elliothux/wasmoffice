///|
/// Thin native ABI shell delegating straight to `wasmoffice/sdk/wire/pptx`.
/// Strictly zero spreadsheet imports.

///|
pub struct PptxSlot {
  inner : @wire_pptx.PptxSlot
}

///|
pub fn PptxSlot::new() -> PptxSlot {
  { inner: @wire_pptx.PptxSlot::new(copy_target_id="native-output"), }
}

///|
pub fn PptxSlot::close(self : PptxSlot) -> Unit {
  self.inner.close()
}

///|
pub fn PptxSlot::take_latest_output(self : PptxSlot) -> Bytes? {
  self.inner.take_latest_output()
}

///|
pub fn PptxSlot::dispatch(
  self : PptxSlot,
  cmd : String,
  obj : Map[String, Json],
  inputs : @wire_common.InputList,
  cancels : @wire_common.CancelRegistry,
) -> String {
  self.inner.dispatch(cmd, obj, inputs, cancels)
}
