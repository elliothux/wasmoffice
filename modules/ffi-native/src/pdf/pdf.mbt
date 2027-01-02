///|
/// Thin native ABI shell delegating straight to `wasmoffice/sdk/wire/pdf`.
/// Zero OOXML, Office, fonts, layout, or view imports.

///|
pub struct PdfSlot {
  inner : @wire_pdf.PdfSlot
}

///|
pub fn PdfSlot::new() -> PdfSlot {
  { inner: @wire_pdf.PdfSlot::new(copy_target_id="native-output"), }
}

///|
pub fn PdfSlot::close(self : PdfSlot) -> Unit {
  self.inner.close()
}

///|
pub fn PdfSlot::take_latest_output(self : PdfSlot) -> Bytes? {
  self.inner.take_latest_output()
}

///|
pub fn PdfSlot::dispatch(
  self : PdfSlot,
  cmd : String,
  obj : Map[String, Json],
  inputs : @wire_common.InputList,
  cancels : @wire_common.CancelRegistry,
) -> String {
  self.inner.dispatch(cmd, obj, inputs, cancels)
}
