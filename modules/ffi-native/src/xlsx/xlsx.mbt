///|
/// Thin native ABI shell delegating straight to `wasmoffice/sdk/wire/xlsx`.

///|
pub struct XlsxSlot {
  inner : @wire_xlsx.XlsxSlot
}

///|
pub fn XlsxSlot::new() -> XlsxSlot {
  { inner: @wire_xlsx.XlsxSlot::new(copy_target_id="native-output"), }
}

///|
pub fn XlsxSlot::close(self : XlsxSlot) -> Unit {
  self.inner.close()
}

///|
pub fn XlsxSlot::take_latest_output(self : XlsxSlot) -> Bytes? {
  self.inner.take_latest_output()
}

///|
pub fn XlsxSlot::dispatch(
  self : XlsxSlot,
  cmd : String,
  obj : Map[String, Json],
  inputs : @wire_common.InputList,
  cancels : @wire_common.CancelRegistry,
) -> String {
  self.inner.dispatch(cmd, obj, inputs, cancels)
}
