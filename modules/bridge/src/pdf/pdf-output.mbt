///|
#derive(ToJson)
priv struct PdfRasterOutput {
  width : Int32
  height : Int32
  bytes : Int32
}

///|
#derive(ToJson)
priv struct PdfImageOutput {
  kind : String
  bytes : Int32
  width : Int32
  height : Int32
  sourceSamples : Bool
  header : @common.ImageHeader?
}
