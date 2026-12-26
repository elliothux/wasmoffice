///|
/// Placement geometry for a plugin-managed custom object.
#derive(@json.FromJson, ToJson)
pub(all) struct CustomObjectGeometryInput {
  x : RequestNumber
  y : RequestNumber
  width : RequestNumber
  height : RequestNumber
  rotation : RequestNumber?
  target : String?
  anchor : String?
}

///|
pub extend CustomObjectGeometryInput with @json.FromJson::{from_json}

///|
pub extend CustomObjectGeometryInput with ToJson::{to_json}

///|
/// Stored placement geometry returned for a custom object.
#derive(ToJson)
pub(all) struct CustomObjectGeometryInfo {
  x : Double
  y : Double
  width : Double
  height : Double
  rotation : Double
  target : String
  anchor : String
}

///|
pub extend CustomObjectGeometryInfo with ToJson::{to_json}

///|
/// Stored metadata and fallback image info for one custom object.
#derive(ToJson(fields(ns(rename="namespace"))))
pub(all) struct CustomObjectInfo {
  pluginId : String
  ns : String
  objectId : String
  version : String
  payloadJson : String
  geometry : CustomObjectGeometryInfo
  vectorScene : Json?
  mediaPart : String
  widthPx : Int32
  heightPx : Int32
}

///|
pub extend CustomObjectInfo with ToJson::{to_json}

///|
/// Request payload for `upsert*CustomObject`.
#derive(@json.FromJson(fields(ns(rename="namespace"))))
pub(all) struct UpsertCustomObjectRequest {
  revision : RequestInt
  pluginId : String
  ns : String
  objectId : String
  version : String
  payloadJson : String
  geometry : CustomObjectGeometryInput
  vectorScene : Json?
  bytes : AttachmentSlot
}

///|
pub extend UpsertCustomObjectRequest with @json.FromJson::{from_json}

///|
/// Request payload for `delete*CustomObject`.
#derive(@json.FromJson(fields(ns(rename="namespace"))))
pub(all) struct DeleteCustomObjectRequest {
  revision : RequestInt
  ns : String
  objectId : String
}

///|
pub extend DeleteCustomObjectRequest with @json.FromJson::{from_json}

///|
/// Request payload for `duplicate*CustomObject`.
#derive(@json.FromJson(fields(ns(rename="namespace"))))
pub(all) struct DuplicateCustomObjectRequest {
  revision : RequestInt
  ns : String
  objectId : String
  newObjectId : String?
  offsetX : RequestNumber?
  offsetY : RequestNumber?
}

///|
pub extend DuplicateCustomObjectRequest with @json.FromJson::{from_json}

///|
/// Request payload for `list*CustomObjects`.
#derive(@json.FromJson(fields(ns(rename="namespace"))))
pub(all) struct ListCustomObjectsRequest {
  revision : RequestInt?
  ns : String?
}

///|
pub extend ListCustomObjectsRequest with @json.FromJson::{from_json}

///|
/// Result payload returned by `upsert*CustomObject` and `duplicate*CustomObject`.
#derive(ToJson)
pub(all) struct CustomObjectMutationResult {
  revision : Int32
  contentRevision : Int32
  object : CustomObjectInfo
  objects : Array[CustomObjectInfo]
}

///|
pub extend CustomObjectMutationResult with ToJson::{to_json}

///|
/// Result payload returned by `delete*CustomObject`.
#derive(ToJson)
pub(all) struct CustomObjectDeleteResult {
  revision : Int32
  contentRevision : Int32
  deleted : Bool
  objectId : String
  objects : Array[CustomObjectInfo]
}

///|
pub extend CustomObjectDeleteResult with ToJson::{to_json}

///|
/// Result payload returned by `list*CustomObjects`.
#derive(ToJson)
pub(all) struct CustomObjectListResult {
  revision : Int32
  objects : Array[CustomObjectInfo]
}

///|
pub extend CustomObjectListResult with ToJson::{to_json}
