///|
pub struct ChartFrame {
  data : ChartData
  primitives : Array[PositionedPrimitive]
  priv native : (
    String,
    (Double, Double, TextProbe, Map[String, String]) -> Array[
      PositionedPrimitive,
    ] raise @failure.Failure,
  )?
}

///|
pub fn ChartFrame::new(data : ChartData) -> ChartFrame {
  { data: data.copy(), primitives: [], native: None, }
}

///|
pub fn ChartFrame::native(
  data : ChartData,
  identity : String,
  paint : (Double, Double, TextProbe, Map[String, String]) -> Array[
    PositionedPrimitive,
  ] raise @failure.Failure,
) -> ChartFrame {
  { data: data.copy(), primitives: [], native: Some((identity, paint)), }
}

///|
fn ChartData::copy(self : ChartData) -> ChartData {
  {
    ..self,
    categories: self.categories.copy(),
    series: self.series.map(series => {
      ..series,
      values: series.values.copy(),
    }),
  }
}

///|
pub impl ToJson for ChartFrame with fn to_json(self) {
  let value = self.data.query()
  if value is Object(fields) && self.native is Some((identity, _)) {
    fields["nativeIdentity"] = Json(identity)
  }
  value
}

///|
pub extend ChartFrame with ToJson::{to_json}

///|
fn ChartFrame::copy(self : ChartFrame) -> ChartFrame {
  { ..self, data: self.data.copy(), primitives: self.primitives.copy(), }
}

///|
fn ChartFrame::prepare(
  self : ChartFrame,
  frame : DrawingFrame,
  probe : TextProbe,
  profile : Map[String, String],
) -> DrawingFrame raise @failure.Failure {
  let primitives = match self.native {
    Some((_, paint)) => paint(frame.width, frame.height, probe, profile)
    None => self.data.paint(frame.width, frame.height, probe, profile)
  }
  { ..frame, content: Chart({ ..self, primitives, }), }
}

///|
fn ChartFrame::cache_units(self : ChartFrame) -> Int32 {
  let identity = self.native.map(value => value.0).unwrap_or("")
  positioned_cache_units(
    [self.data.query().stringify(), identity],
    self.primitives,
  )
}
