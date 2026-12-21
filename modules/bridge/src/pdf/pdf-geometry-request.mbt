///|
fn placement_value(p : @proto.PdfPlacement) -> @model.PdfPlacement {
  {
    x: p.x.value,
    y: p.y.value,
    width: p.width.value,
    height: p.height.value,
    rotation: p.rotation.value,
  }
}

///|
fn crop_value(c : @proto.PdfCropWindow) -> @model.PdfImageCrop {
  { x: c.x.value, y: c.y.value, width: c.width.value, height: c.height.value, }
}
