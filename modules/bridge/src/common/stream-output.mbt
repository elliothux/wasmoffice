///|
#derive(ToJson)
pub struct StreamChunk {
  offset : String
  bytes : Int32
  more : Bool
  validated : Bool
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
  {
    offset: at.to_string(),
    bytes: output.add(chunk),
    more,
    validated: writer.is_validated(),
  }
}
