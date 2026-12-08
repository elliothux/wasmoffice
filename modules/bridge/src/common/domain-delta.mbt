///|
pub struct DomainDelta {
  entries : Map[String, (Int32, Json)]
}

///|
pub fn DomainDelta::new() -> DomainDelta {
  { entries: Map([]), }
}

///|
pub fn DomainDelta::clear(self : DomainDelta) -> Unit {
  self.entries.clear()
}

///|
fn DomainDelta::field(
  self : DomainDelta,
  root : Map[String, Json],
  name : String,
  key : String,
  parent? : String,
) -> Unit {
  let fields = match parent {
    Some(section) => {
      guard root.get(section) is Some(Object(fields)) else { return }
      fields.copy()
    }
    None => root
  }
  guard fields.get(key) is Some(value) else { return }
  let previous = self.entries.get(name)
  fields[key] = match previous {
    Some((epoch, payload)) if physical_equal(payload, value) || payload == value =>
      { "_domain": name, "epoch": epoch }
    _ => {
      let epoch = previous.map(entry => entry.0 + 1).unwrap_or(1)
      self.entries[name] = (epoch, value)
      { "_domain": name, "epoch": epoch, "value": value }
    }
  }
  if parent is Some(section) {
    root[section] = Json::object(fields)
  }
}

///|
pub fn DomainDelta::indexed(
  self : DomainDelta,
  fields : Map[String, Json],
  key : String,
  name : String,
) -> Unit {
  guard fields.get(key) is Some(Array(items) as value) else { return }
  let previous = self.entries.get(name)
  let epoch = previous.map(entry => entry.0 + 1).unwrap_or(1)
  if previous is Some((base, Array(before))) {
    if physical_equal(before, items) {
      fields[key] = { "_domain": name, "epoch": base }
      return
    }
    let changes : Array[Json] = []
    for index, item in items {
      if before.get(index) is Some(old) &&
        (physical_equal(old, item) || old == item) {
        continue
      }
      changes.push(Json::array([Json(index), item]))
    }
    if changes.is_empty() && before.length() == items.length() {
      fields[key] = { "_domain": name, "epoch": base }
      return
    }
    if changes.length() * 2 < items.length() || changes.is_empty() {
      self.entries[name] = (epoch, value)
      fields[key] = {
        "_domain": name,
        "epoch": epoch,
        "base": base,
        "length": items.length(),
        "changes": changes,
      }
      return
    }
  }
  self.entries[name] = (epoch, value)
  fields[key] = { "_domain": name, "epoch": epoch, "value": value }
}

///|
pub fn DomainDelta::presentation(self : DomainDelta, value : Json) -> Json {
  guard value is { "contentRevision": Number(_, ..), "editView": Object(_), .. } &&
    value is Object(fields) else {
    return value
  }
  let result = fields.copy()
  self.field(result, "pptx-sources", "choices", parent="editView")
  self.field(result, "pptx-layouts", "choices", parent="slideLayout")
  self.field(result, "pptx-slides", "slides")
  self.indexed(result, "objects", "pptx-objects")
  Json::object(result)
}

///|
pub fn DomainDelta::workbook(self : DomainDelta, value : Json) -> Json {
  guard value is Object(fields) &&
    fields.contains("tableStyles") &&
    fields.contains("selection") else {
    return value
  }
  let result = fields.copy()
  self.field(result, "xlsx-table-styles", "tableStyles")
  self.field(result, "xlsx-sheets", "sheets")
  Json::object(result)
}

///|
pub fn DomainDelta::pdf(self : DomainDelta, value : Json) -> Json {
  guard value is Object(fields) && fields.get("fields") is Some(Array(form)) else {
    return value
  }
  let result = fields.copy()
  let options : Map[String, Json] = Map([])
  result["fields"] = Json::array(
    form.map(entry => {
      if entry is Object(field) &&
        field.get("id") is Some(String(id)) &&
        field.get("options") is Some(items) {
        let copy = field.copy()
        options[id] = items
        copy.remove("options")
        Json::object(copy)
      } else {
        entry
      }
    }),
  )
  result["fieldOptions"] = Json::object(options)
  self.field(result, "pdf-field-options", "fieldOptions")
  self.field(result, "pdf-pages", "pages")
  Json::object(result)
}
