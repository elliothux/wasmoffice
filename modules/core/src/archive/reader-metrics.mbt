///|
pub(all) struct ReaderMetrics {
  mut peak_entry_cache : Int32
  mut peak_inflate_buffer : Int32
  mut compressed_read_bytes : Int64
  mut inflated_bytes : Int64
  mut reread_inflated_bytes : Int64
  mut peak_row_block_bytes : Int32
  mut peak_dictionary_bytes : Int32
  mut peak_output_buffer_bytes : Int32
  mut scan_bytes : Int64
  mut resident_bytes : Int32
  mut materialized_sheet : Bool
  mut recovery_hits : Int32
}

///|
fn ReaderMetrics::empty() -> ReaderMetrics {
  {
    peak_entry_cache: 0,
    peak_inflate_buffer: 0,
    compressed_read_bytes: 0L,
    inflated_bytes: 0L,
    reread_inflated_bytes: 0L,
    peak_row_block_bytes: 0,
    peak_dictionary_bytes: 0,
    peak_output_buffer_bytes: 0,
    scan_bytes: 0L,
    resident_bytes: 0,
    materialized_sheet: false,
    recovery_hits: 0,
  }
}

///|
let reader_peaks : Ref[ReaderMetrics?] = Ref(None)

///|
/// Measure archive payloads in the current engine instance.
pub fn start_reader_metrics() -> Unit {
  reader_peaks.val = Some(ReaderMetrics::empty())
}

///|
pub fn reader_metrics() -> ReaderMetrics {
  match reader_peaks.val {
    Some(metrics) =>
      {
        peak_entry_cache: metrics.peak_entry_cache,
        peak_inflate_buffer: metrics.peak_inflate_buffer,
        compressed_read_bytes: metrics.compressed_read_bytes,
        inflated_bytes: metrics.inflated_bytes,
        reread_inflated_bytes: metrics.reread_inflated_bytes,
        peak_row_block_bytes: metrics.peak_row_block_bytes,
        peak_dictionary_bytes: metrics.peak_dictionary_bytes,
        peak_output_buffer_bytes: metrics.peak_output_buffer_bytes,
        scan_bytes: metrics.scan_bytes,
        resident_bytes: metrics.resident_bytes,
        materialized_sheet: metrics.materialized_sheet,
        recovery_hits: metrics.recovery_hits,
      }
    None => ReaderMetrics::empty()
  }
}

///|
pub fn measure_reader_payload(
  cache~ : Int32 = 0,
  inflate~ : Int32 = 0,
  row_blocks~ : Int32 = 0,
  dictionary~ : Int32 = 0,
  output_buffer~ : Int32 = 0,
  resident~ : Int32? = None,
) -> Unit {
  if reader_peaks.val is Some(metrics) {
    metrics.peak_entry_cache = metrics.peak_entry_cache.max(cache)
    metrics.peak_inflate_buffer = metrics.peak_inflate_buffer.max(inflate)
    metrics.peak_row_block_bytes = metrics.peak_row_block_bytes.max(row_blocks)
    metrics.peak_dictionary_bytes = metrics.peak_dictionary_bytes.max(
      dictionary,
    )
    metrics.peak_output_buffer_bytes = metrics.peak_output_buffer_bytes.max(
      output_buffer,
    )
    if resident is Some(value) {
      metrics.resident_bytes = value.max(0)
    }
  }
}

///|
pub fn record_stream_io(
  compressed~ : Int64 = 0L,
  inflated~ : Int64 = 0L,
  reread~ : Int64 = 0L,
  scan~ : Int64 = 0L,
  recovery_hit~ : Bool = false,
) -> Unit {
  if reader_peaks.val is Some(metrics) {
    metrics.compressed_read_bytes += compressed
    metrics.inflated_bytes += inflated
    metrics.reread_inflated_bytes += reread
    metrics.scan_bytes += scan
    if recovery_hit {
      metrics.recovery_hits += 1
    }
  }
}

///|
pub fn mark_sheet_materialized() -> Unit {
  if reader_peaks.val is Some(metrics) {
    metrics.materialized_sheet = true
  }
}
