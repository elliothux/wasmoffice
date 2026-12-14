///|
fn Session::chart_workbook_reason(self : Session, object : Object) -> String {
  try {
    let slide = self.current()
    guard object.chart is Some(chart) && !chart.workbook.is_empty() else {
      return "Select a chart with an embedded workbook"
    }
    if slide.tree.document.nodes()[0].name != "sld" {
      return "Edit the embedded workbook in a slide view"
    }
    if !slide.read_only.is_empty() {
      return slide.read_only
    }
    let relationships = self.relationships()
    if relationships
      .filter(item => !item.external && item.target == chart.workbook)
      .length() !=
      1 ||
      relationships
      .filter(item => !item.external && item.target == chart.part)
      .length() !=
      1 ||
      self.slides.fold(init=0, (count, slide) => {
        count +
        slide.objects
        .filter(item => {
          item.chart
          .map(chart_source => chart_source.part == chart.part)
          .unwrap_or(false)
        })
        .length()
      }) !=
      1 {
      return "Shared chart resources require independent copying before editing"
    }
    if object.geometry is None {
      return "Chart geometry is required to edit its workbook"
    }
    if !object.text_reason.is_empty() &&
      object.text_reason != "Edit chart text through chart data" {
      return object.text_reason
    }
    if !object.read_only.is_empty() &&
      ![
        "Group members are read-only", "Extended chart source is read-only", "Combination chart source is read-only",
      ].contains(object.read_only) {
      return object.read_only
    }
    object.chart_content_lock()
  } catch {
    @failure.Failure(message~, ..) => message
  }
}

///|
fn Session::edit_chart_workbook(
  self : Session,
  sheet : String,
  range : String,
  values : Array[Array[String]],
  probe : @layout.TextProbe,
  profile : Map[String, String],
) -> Json raise @failure.Failure {
  guard self.selection.mode == "object" && self.selection.objects is [id] else {
    @failure.reject("invalid-chart", "Select one chart to edit its workbook")
  }
  let original = self.current()
  let object = original.object(id)
  let reason = self.chart_workbook_reason(object)
  guard reason.is_empty() else { @failure.reject("protected-content", reason) }
  let chart = object.chart.unwrap()
  let before = self.media.get(chart.workbook)
  let bytes = before.unwrap_or_else(() => self.opc.read(chart.workbook))
  let workbook = @xlsx.Session::open(bytes, self.budget)
  defer workbook.close()
  workbook.replace_chart_cells(sheet, range, values)
  if workbook.current_revision() == 0 {
    return self.query()
  }
  ignore(workbook.recalculate(workbook.current_revision()))
  let next = workbook.save()
  let document = self.parts
    .get(chart.part)
    .unwrap_or_else(() => self.opc.xml(chart.part))
  let (document, edit) = @chart.refresh_presentation_cache(
    chart.part,
    document,
    (formula, numeric) => workbook.chart_cache_values(formula, numeric),
  )
  let parts = self.parts.copy()
  let media = self.media.copy()
  parts[chart.part] = document
  media[chart.workbook] = next
  let slides = self.slides.copy()
  let index = self.index(original.tree.part)
  let slide = read_slide(
    self.opc,
    self.main,
    self.cache,
    original.tree,
    index~,
    parts~,
    date_time=self.date_time,
    media~,
  )
  let changed = slide.object(id)
  guard changed.chart is Some(resource) && changed.geometry is Some(geometry) else {
    @failure.reject("invalid-chart", changed.diagnostic)
  }
  ignore(resource.paint(geometry.width, geometry.height, probe, profile))
  slides[index] = slide
  self.commit_slides(
    self.main,
    slides,
    [(chart.part, edit)],
    self.selection,
    parts~,
    media~,
    changed_workbooks=Map([(chart.workbook, (before, next))]),
    normalize_geometry=false,
  )
  self.query()
}
