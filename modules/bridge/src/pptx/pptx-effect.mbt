///|
#derive(@json.FromJson)
priv struct GraphicEffectRequest {
  kind : String
  value : @common.RequiredNullable[GraphicEffectInput]
}

///|
#derive(@json.FromJson)
priv struct GraphicEffectInput {
  radius : @common.RequestNumber
  color : String
  opacity : @common.RequestNumber
  distance : @common.RequestNumber
  direction : @common.RequestNumber
}

///|
fn GraphicEffectInput::settings(
  self : GraphicEffectInput,
) -> @model.GraphicEffectSettings {
  {
    radius: self.radius.value,
    color: self.color,
    opacity: self.opacity.value,
    distance: self.distance.value,
    direction: self.direction.value,
  }
}

///|
fn pptx_graphic_effect(
  change : Json,
) -> @model.ObjectEdit raise @failure.Failure {
  guard change is Object(fields) && fields.length() == 3 else {
    @failure.reject("invalid-operation", "Invalid graphic effect fields")
  }
  let request : GraphicEffectRequest = @common.request(change)
  let settings = request.value.value.map(value => value.settings())
  @model.GraphicEffect(request.kind, settings)
}

///|
#derive(@json.FromJson)
priv struct TextOutlineInput {
  color : @common.RequiredNullable[String]
  width : @common.RequestNumber
  opacity : @common.RequestNumber
}

///|
#derive(@json.FromJson)
priv struct TextEffectInput {
  effect : String
  value : @common.RequiredNullable[GraphicEffectInput]
}

///|
fn pptx_text_appearance(
  value : Json,
) -> @model.TextAppearance raise @failure.Failure {
  guard value is Object(fields) else {
    @failure.reject("invalid-operation", "Invalid text appearance input")
  }
  match value {
    { "kind": String("linear"), .. } if fields.length() == 4 => {
      let gradient : LinearGradientRequest = @common.request(value)
      @model.TextGradient(
        @model.Linear(
          pptx_gradient_stops(value),
          gradient.angle.value,
          gradient.scaled,
        ),
      )
    }
    { "kind": String("radial"), .. } if fields.length() == 2 =>
      @model.TextGradient(@model.Radial(pptx_gradient_stops(value)))
    { "kind": String("image"), "key": String(key), .. } if fields.length() == 2 =>
      @model.TextPicture(key)
    { "kind": String("outline"), .. } if fields.length() == 4 => {
      let input : TextOutlineInput = @common.request(value)
      @model.TextOutline(
        input.color.value,
        input.width.value,
        input.opacity.value,
      )
    }
    { "kind": String("effect"), .. } if fields.length() == 3 => {
      let input : TextEffectInput = @common.request(value)
      @model.TextEffect(
        input.effect,
        input.value.value.map(value => value.settings()),
      )
    }
    _ => @failure.reject("invalid-operation", "Unknown text appearance")
  }
}
