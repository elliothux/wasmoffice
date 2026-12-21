///|
#derive(@json.FromJson, ToJson)
pub(all) struct ArchiveBudget {
  fileBytes : RequestInt64
  entryBytes : RequestInt64
  totalBytes : RequestInt64
  retainedBytes : RequestInt
  entries : RequestInt
  xmlDepth : RequestInt
  outputBytes : RequestInt64
}

///|
pub extend ArchiveBudget with @json.FromJson::{from_json}

///|
#derive(@json.FromJson, ToJson)
pub(all) struct PdfBudget {
  fileBytes : RequestInt
  objects : RequestInt
  objectNumber : RequestInt
  pages : RequestInt
  revisions : RequestInt
  depth : RequestInt
  streamBytes : RequestInt
  decodedBytes : RequestInt
  steps : RequestInt
  outputBytes : RequestInt
}

///|
pub extend PdfBudget with @json.FromJson::{from_json}

///|
#derive(ToJson)
pub(all) struct ProtocolError {
  code : String
  message : String
  part : String
  offset : Int32
  stage : String?
  resource : String?
}

///|
#derive(Eq, Debug)
pub(all) enum Format {
  Docx
  Xlsx
  Pptx
  Pdf
}

///|
#derive(Eq, Debug)
pub(all) enum OperationVisibility {
  PublicCommand
  InternalTransport
}

///|
#derive(Eq, Debug)
pub(all) enum OperationAccess {
  ReadOnly
  Mutating
  Lifecycle
}

///|
#derive(Eq, Debug)
pub(all) enum RevisionPolicy {
  NoRevision
  ExplicitRevision
  OptionalRevision
}

///|
#derive(Eq, Debug)
pub(all) enum DecodeStrategy {
  JsonValue
  DirectOutputBytes
  UnwrapField(String)
  OutputBytesField(String)
  OutputBytesFileList
  CompactXlsxViewport
  ConditionalDocxLayout
  CompactPdfSpans
}

///|
#derive(Eq, Debug)
pub(all) struct AttachmentField {
  field : String
  limit : String
}

///|
#derive(Eq, Debug)
pub(all) struct OperationSpec {
  format : Format
  operation : String
  wire_operation : String
  request_type : String
  result_type : String
  visibility : OperationVisibility
  access : OperationAccess
  revision : RevisionPolicy
  batchable : Bool
  attachments : Array[AttachmentField]
  decode : DecodeStrategy
}

///|
pub fn op(
  format : Format,
  operation : String,
  request_type : String,
  result_type : String,
  wire_operation~ : String = "",
  visibility~ : OperationVisibility = PublicCommand,
  access~ : OperationAccess = ReadOnly,
  revision~ : RevisionPolicy = NoRevision,
  batchable~ : Bool = false,
  attachments~ : Array[AttachmentField] = [],
  decode~ : DecodeStrategy = JsonValue,
) -> OperationSpec {
  {
    format,
    operation,
    wire_operation: if wire_operation == "" {
      operation
    } else {
      wire_operation
    },
    request_type,
    result_type,
    visibility,
    access,
    revision,
    batchable,
    attachments,
    decode,
  }
}
