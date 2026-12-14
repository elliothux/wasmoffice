///|
pub(all) struct PageMap {
  source : String
  target : Int32
}

///|
pub(all) struct ConversionResult {
  revision : Int32
  format : String
  status : String
  reason : String
  warnings : Array[String]
  diagnostics : Array[ConversionDiagnostic]
  pages : Array[PageMap]
  bytes : Bytes?
}

///|
#derive(ToJson)
pub(all) struct ConversionDiagnostic {
  page : String
  kind : String
  code : String
  sourceOrder : Int32
  message : String
}

///|
priv struct Page {
  source : String
  width : Double
  height : Double
  lines : Array[@pdf.PdfReadLine]
  tables : Array[@pdf.PdfReadTable]
  images : Array[@pdf.PdfExtractedImage]
  paths : Array[@pdf.PdfExtractedPath]
}
