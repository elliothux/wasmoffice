///|
#derive(@json.FromJson, ToJson)
pub(all) struct GeometryRect {
  x : RequestNumber
  y : RequestNumber
  width : RequestNumber
  height : RequestNumber
}

///|
pub extend GeometryRect with @json.FromJson::{from_json}

///|
pub extend GeometryRect with ToJson::{to_json}

///|
#derive(@json.FromJson, ToJson)
pub(all) struct GeometryObject {
  id : String
  kind : String
  x : RequestNumber
  y : RequestNumber
  width : RequestNumber
  height : RequestNumber
  transform : Array[RequestNumber]
  zIndex : Int32
  readOnly : Bool
}

///|
pub extend GeometryObject with @json.FromJson::{from_json}

///|
pub extend GeometryObject with ToJson::{to_json}

///|
#derive(@json.FromJson, ToJson)
pub(all) struct GeometryCaret {
  offset : RequestInt
  x : RequestNumber
  y : RequestNumber
  height : RequestNumber
  affinity : String
  bidiLevel : RequestInt?
  frameStart : RequestInt?
}

///|
pub extend GeometryCaret with @json.FromJson::{from_json}

///|
pub extend GeometryCaret with ToJson::{to_json}

///|
#derive(@json.FromJson, ToJson)
pub(all) struct GeometryLine {
  paragraph : Int32
  lineIndex : RequestInt
  x : RequestNumber
  y : RequestNumber
  width : RequestNumber
  height : RequestNumber
  vertical : Array[RequestNumber]?
  baseLevel : Int32
  cellClip : GeometryRect?
  readOnlyReason : String
  carets : Array[GeometryCaret]
}

///|
pub extend GeometryLine with @json.FromJson::{from_json}

///|
pub extend GeometryLine with ToJson::{to_json}

///|
#derive(@json.FromJson, ToJson)
pub(all) struct GeometryMergedCell {
  row : RequestInt
  col : RequestInt
  rowSpan : RequestInt
  colSpan : RequestInt
  bounds : GeometryRect
}

///|
pub extend GeometryMergedCell with @json.FromJson::{from_json}

///|
pub extend GeometryMergedCell with ToJson::{to_json}

///|
#derive(@json.FromJson, ToJson)
pub(all) struct GeometryTable {
  id : String
  x : RequestNumber
  y : RequestNumber
  width : RequestNumber
  height : RequestNumber
  rowBounds : Array[RequestNumber]
  colBounds : Array[RequestNumber]
  mergedCells : Array[GeometryMergedCell]
}

///|
pub extend GeometryTable with @json.FromJson::{from_json}

///|
pub extend GeometryTable with ToJson::{to_json}

///|
#derive(@json.FromJson, ToJson)
pub(all) struct PageGeometryIndex {
  revision : RequestInt
  layoutId : RequestInt
  page : RequestInt
  width : RequestNumber
  height : RequestNumber
  objects : Array[GeometryObject]
  lines : Array[GeometryLine]
  tables : Array[GeometryTable]
}

///|
pub extend PageGeometryIndex with @json.FromJson::{from_json}

///|
pub extend PageGeometryIndex with ToJson::{to_json}

///|
#derive(@json.FromJson, ToJson)
pub(all) struct BatchStepError {
  stepIndex : RequestInt
  operation : String
  code : String
  message : String
  part : String
  offset : Int32
}

///|
pub extend BatchStepError with @json.FromJson::{from_json}

///|
pub extend BatchStepError with ToJson::{to_json}

///|
#derive(@json.FromJson, ToJson)
pub(all) struct TemplateLimits {
  maxDepth : RequestInt?
  maxExpandedUnits : RequestInt?
  maxDecodedImageBytes : RequestInt?
  maxOutputBytes : RequestInt?
}

///|
pub extend TemplateLimits with @json.FromJson::{from_json}

///|
pub extend TemplateLimits with ToJson::{to_json}

///|
#derive(@json.FromJson, ToJson)
pub(all) struct TemplateDiagnostic {
  code : String
  severity : String
  field : String
  message : String
  startUtf16 : Int32
  endUtf16 : Int32
}

///|
pub extend TemplateDiagnostic with @json.FromJson::{from_json}

///|
pub extend TemplateDiagnostic with ToJson::{to_json}

///|
#derive(@json.FromJson, ToJson)
pub(all) struct TemplateSchemaField {
  path : String
  kind : String
  required : Bool
  spans : Array[Json]
}

///|
pub extend TemplateSchemaField with @json.FromJson::{from_json}

///|
pub extend TemplateSchemaField with ToJson::{to_json}

///|
#derive(ToJson)
pub(all) struct DiffItem {
  id : String
  kind : String
  summary : String
  leftAnchor : Json?
  rightAnchor : Json?
  locatable : Bool
  recalcImpact : Bool
  details : Json?
}

///|
pub extend DiffItem with ToJson::{to_json}

///|
#derive(ToJson)
pub(all) struct DiffPageResult {
  diffId : String
  total : Int32
  offset : Int32
  limit : Int32
  truncated : Bool
  unrefinedRanges : Array[Json]
  leftRevision : Int32
  rightRevision : Int32
  items : Array[DiffItem]
}

///|
pub extend DiffPageResult with ToJson::{to_json}
