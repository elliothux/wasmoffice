///|
fn pdf_custom_obj_geometry(
  input : @proto_common.CustomObjectGeometryInput,
) -> @model.CustomObjectGeometry {
  {
    x: input.x.value,
    y: input.y.value,
    width: input.width.value,
    height: input.height.value,
    rotation: input.rotation.map(v => v.value).unwrap_or(0.0),
    target: input.target.unwrap_or(""),
    anchor: input.anchor.unwrap_or(""),
  }
}

///|
let p43_object_handlers : Map[
  String,
  (Context, @model.PdfSession, Json) -> String raise @failure.Failure,
] = {
  "upsertPdfCustomObject": (context, session, input) => {
    let command : @proto_common.UpsertCustomObjectRequest = @proto_common.request(
      input,
    )
    let png = context.inputs.read(command.bytes.slot, @layout.ImageBytes)
    session
    .upsert_custom_object(
      command.revision.value,
      {
        pluginId: command.pluginId,
        ns: command.ns,
        objectId: command.objectId,
        version: command.version,
        payloadJson: command.payloadJson,
        geometry: pdf_custom_obj_geometry(command.geometry),
        vectorScene: command.vectorScene,
      },
      png,
    )
    .stringify()
  },
  "deletePdfCustomObject": (_context, session, input) => {
    let command : @proto_common.DeleteCustomObjectRequest = @proto_common.request(
      input,
    )
    session
    .delete_custom_object(command.revision.value, command.ns, command.objectId)
    .stringify()
  },
  "duplicatePdfCustomObject": (_context, session, input) => {
    let command : @proto_common.DuplicateCustomObjectRequest = @proto_common.request(
      input,
    )
    session
    .duplicate_custom_object(
      command.revision.value,
      command.ns,
      command.objectId,
      new_object_id=command.newObjectId,
      offset_x=command.offsetX.map(v => v.value).unwrap_or(12.0),
      offset_y=command.offsetY.map(v => v.value).unwrap_or(12.0),
    )
    .stringify()
  },
  "listPdfCustomObjects": (_context, session, input) => {
    let command : @proto_common.ListCustomObjectsRequest = @proto_common.request(
      input,
    )
    session
    .list_custom_objects(
      revision?=command.revision.map(v => v.value),
      ns?=command.ns,
    )
    .stringify()
  },
}
