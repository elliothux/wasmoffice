///|
#derive(ToJson)
pub struct StreamChunk {
  offset : String
  bytes : Int32
  more : Bool
  validated : Bool
  host : Bool
  host_part : String
  host_at : String
  host_bytes : Int32
}

///|
/// Emits one ZIP chunk. The offset is decimal text so it is not limited to 32 bits.
pub fn pull_stream_chunk(
  output : OutputBytes,
  writer : @archive.StreamWriter,
) -> StreamChunk raise @failure.Failure {
  let mut chunk : Bytes = b""
  let mut at : Int64 = 0
  let more = writer.write_next((offset, bytes) => {
    at = offset
    chunk = bytes.to_owned()
  })
  if writer.take_host() is Some(span) {
    return {
      offset: span.offset.to_string(),
      bytes: output.add(b""),
      more: true,
      validated: false,
      host: true,
      host_part: span.part,
      host_at: span.at.to_string(),
      host_bytes: span.length,
    }
  }
  {
    offset: at.to_string(),
    bytes: output.add(chunk),
    more,
    validated: writer.is_validated(),
    host: false,
    host_part: "",
    host_at: "0",
    host_bytes: 0,
  }
}

///|
pub fn reader_metrics_json(
  ranges : Int32,
  metrics : @archive.ReaderMetrics,
) -> Json {
  {
    "peakRangeBytes": ToJson::to_json(ranges),
    "peakEntryCacheBytes": ToJson::to_json(metrics.peak_entry_cache),
    "peakInflateBufferBytes": ToJson::to_json(metrics.peak_inflate_buffer),
    "compressedReadBytes": ToJson::to_json(
      metrics.compressed_read_bytes.to_double(),
    ),
    "inflatedBytes": ToJson::to_json(metrics.inflated_bytes.to_double()),
    "rereadInflatedBytes": ToJson::to_json(
      metrics.reread_inflated_bytes.to_double(),
    ),
    "peakRowBlockBytes": ToJson::to_json(metrics.peak_row_block_bytes),
    "peakDictionaryBytes": ToJson::to_json(metrics.peak_dictionary_bytes),
    "peakOutputBufferBytes": ToJson::to_json(metrics.peak_output_buffer_bytes),
    "scanBytes": ToJson::to_json(metrics.scan_bytes.to_double()),
    "residentBytes": ToJson::to_json(metrics.resident_bytes),
    "materializedSheet": ToJson::to_json(metrics.materialized_sheet),
    "recoveryHits": ToJson::to_json(metrics.recovery_hits),
  }
}
