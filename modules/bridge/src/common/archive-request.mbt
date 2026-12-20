///|
#derive(@json.FromJson)
priv struct ArchiveBudgetFields {
  fileBytes : RequestInt64
  entryBytes : RequestInt64
  totalBytes : RequestInt64
  retainedBytes : RequestInt
  entries : RequestInt
  xmlDepth : RequestInt
  outputBytes : RequestInt64
}

///|
pub struct RequestArchiveBudget {
  value : @archive.Budget
}

///|
pub extend RequestArchiveBudget with @json.FromJson::{from_json}

///|
pub impl @json.FromJson for RequestArchiveBudget with fn from_json(input, path) {
  let fields : ArchiveBudgetFields = @json.from_json(input, path~)
  {
    value: {
      file_bytes: fields.fileBytes.value,
      entry_bytes: fields.entryBytes.value,
      total_bytes: fields.totalBytes.value,
      retained_bytes: fields.retainedBytes.value,
      entries: fields.entries.value,
      xml_depth: fields.xmlDepth.value,
      output_bytes: fields.outputBytes.value,
    },
  }
}
