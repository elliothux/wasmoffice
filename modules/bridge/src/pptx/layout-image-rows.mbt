///|
fn row_image(command : Json) -> (Map[String, Json], Map[String, Json])? {
  if command is Object(fields) &&
    fields.get("op") == Some(Json("image")) &&
    !fields.contains("crop") &&
    fields.get("image") is Some(Object(image)) {
    Some((fields, image))
  } else {
    None
  }
}

///|
fn pack_region_image_rows(region : Json) -> Json? {
  guard region is Object(fields) &&
    fields.get("commands") is Some(Array(commands)) else {
    return None
  }
  let mut packed : Array[Json]? = None
  let mut index = 0
  while index < commands.length() {
    let first = commands[index]
    let mut end = index + 1
    if end < commands.length() &&
      row_image(first) is Some((first_fields, image)) {
      let preserve = first_fields.get("preservePixels")
      let key = image.get("key")
      let interpolate = image.get("interpolate")
      let width = image.get("width")
      let height = image.get("height")
      let y = image.get("y")
      let xs : Array[Json] = []
      while end < commands.length() {
        guard row_image(commands[end]) is Some((next_fields, next)) &&
          next_fields.get("preservePixels") == preserve &&
          next.get("key") == key &&
          next.get("interpolate") == interpolate &&
          next.get("width") == width &&
          next.get("height") == height &&
          next.get("y") == y &&
          next.get("x") is Some(Number(_, ..) as x) else {
          break
        }
        xs.push(x)
        end += 1
      }
      if end > index + 1 {
        let output = match packed {
          Some(output) => output
          None => {
            let output = commands[:index].to_owned()
            packed = Some(output)
            output
          }
        }
        output.push({ "op": "imageRow", "first": first, "xs": Json::array(xs) })
        index = end
        continue
      }
    }
    if packed is Some(output) {
      output.push(first)
    }
    index += 1
  }
  guard packed is Some(output) else { return None }
  let result = fields.copy()
  result["commands"] = Json::array(output)
  Some(Json::object(result))
}

///|
fn pack_layout_image_rows(layout : Json) -> Json {
  guard layout is Object(fields) &&
    fields.get("regions") is Some(Array(regions)) else {
    return layout
  }
  let mut packed : Array[Json]? = None
  for index, region in regions {
    if pack_region_image_rows(region) is Some(replacement) {
      let output = match packed {
        Some(output) => output
        None => {
          let output = regions.copy()
          packed = Some(output)
          output
        }
      }
      output[index] = replacement
    }
  }
  guard packed is Some(output) else { return layout }
  let result = fields.copy()
  result["regions"] = Json::array(output)
  result["imageRows"] = Json(true)
  Json::object(result)
}
