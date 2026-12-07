///|
fn Session::axis_chart_references(
  self : Session,
  target : String,
  change : AxisChange,
  parts : Map[String, @xml.Document],
  edits : Array[(String, @xml.Edit)],
) -> Unit raise @failure.Failure {
  let seen : Set[String] = Set([])
  for sheet in self.sheets {
    if self.picture_drawing(sheet) is None {
      continue
    }
    guard self.font_context is Some((probe, profile)) else {
      @failure.reject(
        "missing-font", "Measure worksheet charts before structural editing",
      )
    }
    let objects = self.sheet_objects(
      sheet,
      self.resolved_dimensions(sheet, probe, profile),
    )
    for object in objects {
      guard object.chart is Some((part, chart)) && !seen.contains(part) else {
        continue
      }
      guard seen.length() < 256 else {
        @failure.reject(
          "limit-exceeded", "Structural chart references exceed budget",
        )
      }
      seen.insert(part)
      let original = parts.get(part).unwrap_or_else(() => self.part_xml(part))
      let tree = Tree::new(original)
      let changes : Array[@xml.SourceChange] = []
      let mut broken = false
      for node in original.nodes() {
        if node.uri != chart_uri ||
          node.name != "f" ||
          broken_chart_reference(node.text) {
          continue
        }
        let text = axis_formula(node.text, Some(sheet.name), target, change)
        broken = broken || newly_broken_chart_reference(node.text, text)
        changes.append(axis_text_change(tree, node, text))
      }
      if !changes.is_empty() {
        let (document, edit) = original.edit_source(changes)
        parts[part] = document
        edits.push((part, edit))
        if broken {
          object.freeze_chart_cache(part, parts, edits)
        }
      }
      if !chart.point_colors.is_empty() {
        shift_chart_point_colors(
          chart,
          part,
          parts.get(part).unwrap_or(original),
          sheet.name,
          target,
          change,
          parts,
          edits,
        )
      }
    }
  }
}

///|
fn AxisChange::chart_vector_offsets(
  self : AxisChange,
  formula : String,
  owner : String,
  target : String,
) -> (Int32, Array[Int32?])? raise @failure.Failure {
  if broken_chart_reference(formula) {
    return None
  }
  guard parse_formula(formula) is Reference(sheet, first, last) &&
    sheet.unwrap_or(owner).to_lower() == target.to_lower() else {
    return None
  }
  let before = first.range(last.unwrap_or(first))
  // The caller freezes fully deleted references before remapping surviving vectors.
  guard self.range(before) is Some(after) else { return None }
  let count = after.bottom - after.top + after.right - after.left + 1
  guard count <= 256 else {
    @failure.reject(
      "limit-exceeded", "Chart reference exceeds 256 linear cells",
    )
  }
  let length = before.bottom - before.top + before.right - before.left + 1
  let offsets = Array::makei(length, offset => {
    let address : Address = {
      row: before.top + (if before.top == before.bottom { 0 } else { offset }),
      column: before.left +
      (if before.left == before.right { 0 } else { offset }),
    }
    self
    .address(address)
    .filter(point => after.contains(point))
    .map(point => point.row - after.top + point.column - after.left)
  })
  if count == length &&
    offsets.mapi((index, offset) => offset == Some(index)).all(x => x) {
    None
  } else {
    Some((count, offsets))
  }
}

///|
fn shift_chart_point_colors(
  original : @chart.WorksheetChart,
  part : String,
  document : @xml.Document,
  owner : String,
  target : String,
  change : AxisChange,
  parts : Map[String, @xml.Document],
  edits : Array[(String, @xml.Edit)],
) -> Unit raise @failure.Failure {
  let offsets = original.values.map(formula => {
    change.chart_vector_offsets(formula, owner, target)
  })
  let category_offsets = change.chart_vector_offsets(
    original.categories,
    owner,
    target,
  )
  guard category_offsets is Some(_) || offsets.any(offset => offset is Some(_)) else {
    return
  }
  let stored = @chart.read_worksheet(part, document)
  let points : Map[(Int32, Int32), String] = Map([])
  for (series, point), color in stored.point_colors {
    match offsets[series] {
      Some((_, indices)) =>
        if indices.get(point).bind(index => index) is Some(next) {
          points[(series, next)] = color
        }
      None => points[(series, point)] = color
    }
  }
  let categories = if category_offsets is Some((length, indices)) {
    let categories = Array::make(length, "")
    for index, destination in indices {
      if destination is Some(destination) {
        categories[destination] = stored.data.categories
          .get(index)
          .unwrap_or("")
      }
    }
    categories
  } else {
    stored.data.categories
  }
  let series = stored.data.series.mapi((index, source) => {
    guard offsets[index] is Some((length, indices)) else { return source }
    let values = Array::make(length, None)
    for index, destination in indices {
      if destination is Some(destination) {
        values[destination] = source.values.get(index).bind(value => value)
      }
    }
    { ..source, values, }
  })
  let next = {
    ..stored,
    data: { ..stored.data, categories, series, },
    point_colors: points,
  }
  write_chart_cache(part, document, stored, next, parts, edits)
}
