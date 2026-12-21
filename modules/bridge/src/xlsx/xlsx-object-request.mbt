///|
fn object_frame_rect(frame : @proto.XlsxObjectFrameInput) -> @layout.Border {
  {
    x: frame.x.value,
    y: frame.y.value,
    width: frame.width.value,
    height: frame.height.value,
  }
}

///|
fn picture_crop_values(
  crop : Array[@common.RequestNumber],
) -> Array[Double] raise @failure.Failure {
  guard crop.length() == 4 else {
    @failure.reject(
      "invalid-operation", "Four picture crop values are required",
    )
  }
  crop.map(item => item.value)
}
