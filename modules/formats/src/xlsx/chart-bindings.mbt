///|
pub const ChartReferenceUnits : Int32 = 1024

///|
let chart_uri = "http://schemas.openxmlformats.org/drawingml/2006/chart"

///|
fn broken_chart_reference(text : String) -> Bool {
  if text == "#REF!" {
    return true
  }
  if !text.has_prefix("#REF!") {
    return false
  }
  try (parse_formula(text[5:].to_owned()) is Reference(None, _, _)) catch {
    @failure.Failure(..) => false
  }
}

///|
fn chart_binding_reason(chart : @chart.WorksheetChart) -> String {
  if chart_references(chart).any(broken_chart_reference) {
    "A chart source was deleted; cached values are shown until its references are rebound"
  } else {
    ""
  }
}

///|
fn chart_references(chart : @chart.WorksheetChart) -> Array[String] {
  (if chart.categories.is_empty() &&
    (chart.native_circular is Some(_) || chart.native_surface is Some(_)) {
    []
  } else {
    [chart.categories]
  }) +
  chart.names.filter(name => !name.is_empty()) +
  chart.values +
  chart.native_bubble
  .map(bubble => bubble.size_sources.filter_map(source => source))
  .unwrap_or([])
}

///|
fn Session::chart_reference_range(
  self : Session,
  formula : String,
  owner : String,
  work : FormulaWork,
) -> (Int32, Range) raise @failure.Failure {
  guard formula.length() <= ChartReferenceUnits &&
    parse_formula(formula) is Reference(target, first, last) else {
    @failure.reject(
      "unsupported-chart", "Chart data requires a worksheet cell range",
    )
  }
  let index = referenced_sheet(self.sheets, self.sheet_index(owner), target)
  let range = first.range(last.unwrap_or(first))
  guard (range.top == range.bottom || range.left == range.right) &&
    range.bottom - range.top + range.right - range.left < 256 else {
    @failure.reject(
      "limit-exceeded", "Chart reference exceeds 256 linear cells",
    )
  }
  work.spend(amount=range.bottom - range.top + range.right - range.left + 1)
  (index, range)
}

///|
fn Session::chart_reference_values(
  self : Session,
  formula : String,
  owner : String,
  work : FormulaWork,
  inputs~ : ChartInputs? = None,
) -> Array[Value] raise @failure.Failure {
  if inputs is Some(inputs) &&
    !inputs.pending &&
    inputs.references.get(formula) is Some(cells) {
    work.spend(amount=cells.length())
    return cells.map(cell => cell.value)
  }
  let (index, range) = self.chart_reference_range(formula, owner, work)
  let sheet = self.sheets[index]
  Array::makei(range.bottom - range.top + range.right - range.left + 1, offset => {
    let address : Address = {
      row: range.top + (if range.top == range.bottom { 0 } else { offset }),
      column: range.left + (if range.left == range.right { 0 } else { offset }),
    }
    let name = address.name()
    let cell = sheet.cells.get(name)
    guard cell.map(cell => cell.calculation_supported).unwrap_or(true) else {
      @failure.reject(
        "unsupported-chart",
        "Chart cell value requires support: " + name,
      )
    }
    let calculated = self.calculation.bind(calculation => {
      calculation.values.get((index, address))
    })
    guard cell.bind(cell => cell.formula) is None || calculated is Some(_) else {
      @failure.reject("unsupported-chart", "Chart formulas must be calculated")
    }
    calculated.unwrap_or(cell.map(cell => cell.value).unwrap_or(Blank))
  })
}

///|
fn chart_label(value : Value) -> String raise @failure.Failure {
  match value {
    Text(text) => text
    Number(value) => value.to_string()
    Blank => ""
    _ =>
      @failure.reject(
        "unsupported-chart", "Chart labels require text, numbers or blanks",
      )
  }
}

///|
/// Resolve linear chart references from the calculated values of an embedded workbook.
pub fn Session::chart_cache_values(
  self : Session,
  formula : String,
  numeric : Bool,
) -> Array[String] raise @failure.Failure {
  self.check()
  self
  .chart_reference_values(formula, self.selection.0, self.formula_work())
  .map(value => {
    match value {
      Number(value) => value.to_string()
      Text(text) if !numeric => text
      Boolean(value) if !numeric => if value { "TRUE" } else { "FALSE" }
      _ => ""
    }
  })
}

///|
/// Replace a named worksheet range while preserving the workbook and its other sheets.
pub fn Session::replace_chart_cells(
  self : Session,
  sheet : String,
  range : String,
  values : Array[Array[String]],
) -> Unit raise @failure.Failure {
  self.check()
  guard self.sheets.iter().find_first(value => value.name == sheet)
    is Some(target) else {
    @failure.reject("invalid-sheet", "Chart worksheet name does not exist")
  }
  ignore(self.replace(self.revision, target.id, range, values))
}

///|
fn Session::resolved_chart(
  self : Session,
  owner : String,
  chart : @chart.WorksheetChart,
  work : FormulaWork,
  inputs~ : ChartInputs? = None,
) -> @chart.WorksheetChart raise @failure.Failure {
  let categories = if broken_chart_reference(chart.categories) ||
    (
      chart.categories.is_empty() &&
      (chart.native_circular is Some(_) || chart.native_surface is Some(_))
    ) {
    chart.data.categories
  } else {
    self
    .chart_reference_values(chart.categories, owner, work, inputs~)
    .map(chart_label)
  }
  let series = chart.names.mapi((index, formula) => {
    let name = if formula.is_empty() || broken_chart_reference(formula) {
      chart.data.series[index].name
    } else {
      guard self.chart_reference_values(formula, owner, work, inputs~)
        is [title] else {
        @failure.reject(
          "unsupported-chart", "Chart series title requires one cell",
        )
      }
      chart_label(title)
    }
    let values = if broken_chart_reference(chart.values[index]) {
      chart.data.series[index].values.map(value => {
        value.map(value => Value::Number(value)).unwrap_or(Blank)
      })
    } else {
      self.chart_reference_values(chart.values[index], owner, work, inputs~)
    }
    @layout.ChartSeries::{
      name: if name.is_empty() {
        "Series " + (index + 1).to_string()
      } else {
        name
      },
      values: values.map(value => {
        match value {
          Number(value) => Some(value)
          _ => None
        }
      }),
    }
  })
  let data = { ..chart.data, categories, series, }
  data.validate_sources()
  let result = { ..chart, data, }
  if chart.native_bubble is Some(bubble) {
    result.with_bubble_sizes(
      bubble.size_sources.mapi((index, source) => {
        if source is Some(source) && !broken_chart_reference(source) {
          self
          .chart_reference_values(source, owner, work, inputs~)
          .map(value => {
            match value {
              Number(number) => Some(number)
              _ => None
            }
          })
        } else {
          bubble.sizes[index]
        }
      }),
    )
  } else {
    result
  }
}

///|
fn Session::maintain_charts(
  self : Session,
  sheets : Array[Sheet],
  workbook : @xml.Document,
  calculation : Calculation,
  parts : Map[String, @xml.Document],
  edits : Array[(String, @xml.Edit)],
  media : Map[String, Bytes],
  recalculate~ : Bool = false,
) -> Array[(Int32, Range)] raise @failure.Failure {
  let view = {
    ..self,
    sheets,
    workbook,
    parts,
    media,
    calculation: Some(calculation),
  }
  let links = view.relationships()
  let drawings = links.filter(link => {
    !link.external &&
    link.kind == relationship_uri + "drawing" &&
    sheets.any(sheet => sheet.id == link.owner)
  })
  let work : FormulaWork = self.formula_work(names=calculation.names)
  let seen : Set[String] = Set([])
  let bindings : Array[(Int32, Range)] = []
  let relationship_namespace = relationship_uri[:relationship_uri.length() - 1].to_owned()
  let mut original_drawing : (String, @xml.Document)? = None
  for link in links {
    if link.external || link.kind != relationship_uri + "chart" {
      continue
    }
    guard drawings.iter().find_first(drawing => drawing.target == link.owner)
      is Some(drawing) else {
      continue
    }
    // Read candidate replacements first and reuse only the immutable archive part.
    let document = parts
      .get(link.owner)
      .unwrap_or_else(() => {
        match original_drawing {
          Some((owner, document)) if owner == link.owner => document
          _ => {
            let document = self.opc.xml(link.owner)
            original_drawing = Some((link.owner, document))
            document
          }
        }
      })
    if !document
      .nodes()
      .any(node => {
        node.uri == chart_uri &&
        node.name == "chart" &&
        node.attribute("id", uri=relationship_namespace) == Some(link.id)
      }) {
      continue
    }
    guard !seen.contains(link.target) && seen.length() < 256 else {
      @failure.reject(
        "unsupported-chart", "Shared or excessive worksheet chart parts require independent ownership",
      )
    }
    seen.insert(link.target)
    let original = view.part_xml(link.target)
    let chart = @chart.read_worksheet(link.target, original)
    let inputs = view.chart_input_state(drawing.owner, chart, work)
    for cells in inputs.references.values() {
      if cells is [first, ..] {
        let last = cells.last().unwrap()
        bindings.push(
          (
            view.sheet_index(first.sheet),
            {
              top: first.address.row,
              bottom: last.address.row,
              left: first.address.column,
              right: last.address.column,
            },
          ),
        )
      }
    }
    if calculation.manual && !recalculate && inputs.has_formula {
      continue
    }
    if inputs.pending {
      guard self.part_xml(link.target).source() == original.source() &&
        self.chart_input_state(drawing.owner, chart, work) == inputs else {
        @failure.reject(
          "protected-content", "Change affects an uncalculated chart source",
        )
      }
      continue
    }
    let next = view.resolved_chart(
      drawing.owner,
      chart,
      work,
      inputs=Some(inputs),
    )
    if next.data == chart.data &&
      next.native_bubble.map(bubble => bubble.sizes) ==
      chart.native_bubble.map(bubble => bubble.sizes) {
      continue
    }
    if next.has_native_format() {
      let (document, edit) = next.update_caches(link.target, original)
      parts[link.target] = document
      edits.push((link.target, edit))
      continue
    }
    let root = original.nodes()[0]
    guard !original.source().contains("<!--") &&
      !original.source()[root.start:root.end].contains("<?") else {
      @failure.reject(
        "protected-content", "Chart annotations require source-preserving cache editing",
      )
    }
    let (document, edit) = pivot_root_edit(
      original,
      next.markup().split("?>").last().unwrap().to_owned(),
    )
    parts[link.target] = document
    edits.push((link.target, edit))
  }
  bindings
}
