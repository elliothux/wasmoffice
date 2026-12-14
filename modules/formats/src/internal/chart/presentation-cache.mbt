///|
/// Refresh native chart cache values without altering the formulas, layout, or styles.
pub fn refresh_presentation_cache(
  part : String,
  document : @xml.Document,
  resolve : (String, Bool) -> Array[String] raise @failure.Failure,
) -> (@xml.Document, @xml.Edit) raise @failure.Failure {
  let tree = Tree::new(part, document)
  let changes : Array[@xml.SourceChange] = []
  let mut source_count = 0
  let values = fn(
    formula : String,
    numeric : Bool,
  ) -> Array[String] raise @failure.Failure {
    source_count += 1
    guard source_count <= 128 else {
      @failure.reject("limit-exceeded", "Chart exceeds 128 workbook sources")
    }
    let result = resolve(formula, numeric)
    guard result.all(value => value.length() <= 256 && @xml.valid_text(value)) else {
      @failure.reject(
        "invalid-chart", "Chart cell text exceeds the supported cache limits",
      )
    }
    result
  }
  for node in document.nodes() {
    let source : Ref = { tree, node, }
    if node.uri == chart_uri && ["numRef", "strRef"].contains(node.name) {
      let numeric = node.name == "numRef"
      let formula = chart_child(source, "f").node.text
      let cache = chart_child(
        source,
        if numeric {
          "numCache"
        } else {
          "strCache"
        },
      )
      worksheet_cache_points(cache, values(formula, numeric), numeric, changes)
    } else if node.uri == ChartExUri &&
      ["numDim", "strDim", "txData"].contains(node.name) &&
      source.child("f", uri=ChartExUri) is Some(formula) {
      if node.name == "txData" {
        let current = source.extended_child("v").node
        guard values(formula.node.text, false) is [text] else {
          @failure.reject(
            "unsupported-chart", "Chart title requires one workbook cell",
          )
        }
        if current.text != text {
          changes.push(chart_cache_text(tree, current, text))
        }
      } else {
        let numeric = node.name == "numDim"
        let cache = source.extended_child("lvl")
        worksheet_cache_points(
          cache,
          values(formula.node.text, numeric),
          numeric,
          changes,
          extended=true,
        )
      }
    }
  }
  guard source_count > 0 else {
    @failure.reject(
      "protected-content", "The chart has no editable workbook references",
    )
  }
  document.edit_source(changes)
}
