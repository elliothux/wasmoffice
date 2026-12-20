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
