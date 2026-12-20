///|
let reader_peaks : Ref[(Int32, Int32)?] = Ref(None)

///|
/// Measure archive payloads in the current engine instance.
pub fn start_reader_metrics() -> Unit {
  reader_peaks.val = Some((0, 0))
}

///|
pub fn reader_metrics() -> (Int32, Int32) {
  reader_peaks.val.unwrap_or((0, 0))
}

///|
fn measure_reader_payload(cache~ : Int32 = 0, inflate~ : Int32 = 0) -> Unit {
  if reader_peaks.val is Some((cached, inflated)) {
    reader_peaks.val = Some((cached.max(cache), inflated.max(inflate)))
  }
}
