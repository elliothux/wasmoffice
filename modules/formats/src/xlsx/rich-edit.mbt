///|
let rich_cell_reason = "Rich text cell is read-only"

///|
#derive(@json.FromJson, ToJson)
pub(all) struct CopiedRichRun {
  text : String
  properties : Map[String, Array[(String, String)]]
}

///|
let rich_run_properties : Array[String] = [
  "rFont", "charset", "family", "b", "i", "strike", "outline", "shadow", "condense",
  "extend", "color", "sz", "u", "vertAlign", "scheme",
]

///|
fn plain_rich_run(text : String) -> CopiedRichRun {
  { text, properties: Map([]), }
}

///|
fn read_editable_rich_runs(
  tree : Tree,
  root : @xml.Node,
  work : FormulaWork,
) -> Array[CopiedRichRun] raise @failure.Failure {
  let fragment = tree.document.source_view(root.start, root.end)
  guard !fragment.contains("<!--") && !fragment.contains("<?") else {
    @failure.reject(
      "protected-content", "Rich text contains unsupported annotations",
    )
  }
  conditional_node(tree, root, [], ["r"])
  guard root.text.trim().is_empty() else {
    @failure.reject(
      "protected-content", "Rich text root contains unexpected text",
    )
  }
  let runs = tree.all(root.id, "r")
  guard runs.length() <= 4096 else {
    @failure.reject("limit-exceeded", "Rich text run count exceeds budget")
  }
  runs.map(run => {
    work.spend()
    conditional_node(tree, run, [], ["rPr", "t"])
    guard run.text.trim().is_empty() && tree.one(run.id, "t") is Some(text) else {
      @failure.reject(
        "protected-content", "Rich text run lacks a supported text node",
      )
    }
    guard tree.children.get(text.id).unwrap_or([]).is_empty() &&
      text.attributes.all(attr => {
        attr.name == "space" &&
        attr.uri == "http://www.w3.org/XML/1998/namespace" &&
        ["default", "preserve"].contains(attr.value)
      }) else {
      @failure.reject(
        "protected-content", "Rich text has unsupported spacing metadata",
      )
    }
    let decoded = decode_text(text.text)
    work.spend(amount=decoded.length())
    let properties : Map[String, Array[(String, String)]] = Map([])
    if tree.one(run.id, "rPr") is Some(style) {
      conditional_node(tree, style, [], rich_run_properties)
      guard style.text.trim().is_empty() else {
        @failure.reject(
          "protected-content", "Rich text properties contain unexpected text",
        )
      }
      for child in tree.children.get(style.id).unwrap_or([]) {
        conditional_node(tree, child, rich_run_attributes(child.name), [])
        guard !properties.contains(child.name) && child.text.trim().is_empty() else {
          @failure.reject(
            "protected-content", "Rich text font properties are ambiguous",
          )
        }
        properties[child.name] = [
          for attr in child.attributes => (attr.name, attr.value)
        ]
      }
    }
    { text: decoded, properties, }
  })
}

///|
fn stitch_rich_runs(runs : Array[CopiedRichRun]) -> Array[CopiedRichRun] {
  let result : Array[CopiedRichRun] = []
  for run in runs {
    if run.text.is_empty() {
      continue
    }
    if result.last() is Some(previous) &&
      previous.properties.length() == run.properties.length() &&
      previous.properties
      .iter()
      .all(item => run.properties.get(item.0) == Some(item.1)) {
      result[result.length() - 1] = {
        ..previous,
        text: previous.text + run.text,
      }
    } else {
      result.push(run)
    }
  }
  result
}

///|
fn rich_run_slice(
  runs : Array[CopiedRichRun],
  start : Int32,
  end : Int32,
) -> Array[CopiedRichRun] {
  let result : Array[CopiedRichRun] = []
  let mut offset = 0
  for run in runs {
    let next = offset + run.text.length()
    if start < next && end > offset {
      let first = (start - offset).max(0)
      let last = (end - offset).min(run.text.length())
      result.push({ ..run, text: run.text[first:last].to_owned(), })
    }
    offset = next
    if offset >= end {
      break
    }
  }
  result
}

///|
fn rich_replacement(
  runs : Array[CopiedRichRun],
  old : String,
  text : String,
) -> Array[CopiedRichRun] {
  if old == text {
    return runs
  }
  let limit = old.length().min(text.length())
  let mut start = 0
  while start < limit && old[start] == text[start] {
    start += 1
  }
  if old.get_view(end=start) is None || text.get_view(end=start) is None {
    start -= 1
  }
  let mut suffix = 0
  while suffix < limit - start &&
        old[old.length() - suffix - 1] == text[text.length() - suffix - 1] {
    suffix += 1
  }
  if old.get_view(start=old.length() - suffix) is None ||
    text.get_view(start=text.length() - suffix) is None {
    suffix -= 1
  }
  let prefix = rich_run_slice(runs, 0, start)
  let tail = rich_run_slice(runs, old.length() - suffix, old.length())
  let middle = text[start:text.length() - suffix].to_owned()
  let inherited = prefix
    .last()
    .unwrap_or_else(() => {
      rich_run_slice(runs, start, old.length())
      .get(0)
      .unwrap_or_else(() => plain_rich_run(""))
    })
  let replacement = { ..inherited, text: middle, }
  stitch_rich_runs([..prefix, replacement, ..tail])
}

///|
fn rich_format_run(run : CopiedRichRun, patch : CellFormat) -> CopiedRichRun {
  let properties = run.properties.copy()
  for
    (name, option) in [
      ("rFont", patch.family),
      ("sz", patch.size.map(Double::to_string)),
      ("b", patch.bold.map(flag => if flag { "1" } else { "0" })),
      ("i", patch.italic.map(flag => if flag { "1" } else { "0" })),
      ("u", patch.underline.map(flag => if flag { "single" } else { "none" })),
      ("strike", patch.strike.map(flag => if flag { "1" } else { "0" })),
      ("vertAlign", patch.script),
    ] {
    if option is Some(value) {
      properties[name] = [("val", value)]
    }
  }
  if patch.family is Some(_) {
    properties.remove("scheme")
  }
  if patch.color is Some(color) {
    properties["color"] = [("rgb", "FF" + color)]
  }
  { ..run, properties, }
}

///|
fn rich_runs_markup(
  runs : Array[CopiedRichRun],
  prefix : String,
) -> String raise @failure.Failure {
  let out = StringBuilder()
  out <+ "<\{prefix}is>"
  for run in runs {
    out <+ "<\{prefix}r>"
    if !run.properties.is_empty() {
      out <+ "<\{prefix}rPr>"
      for name in rich_run_properties {
        if run.properties.get(name) is Some(attrs) {
          out <+ "<\{prefix}\{name}"
          for (key, value) in attrs {
            out <+ " \{key}=\"\{escaped_attribute(value)}\""
          }
          out <+ "/>"
        }
      }
      out <+ "</\{prefix}rPr>"
    }
    out <+
      "<\{prefix}t xml:space=\"preserve\">\{encode_text(run.text)}</\{prefix}t></\{prefix}r>"
  }
  out <+ "</\{prefix}is>"
  out.to_string()
}

///|
/// Replaces one cell's text and optionally styles a UTF-16 selection in the replacement.
pub fn Session::edit_rich_text(
  self : Session,
  revision : Int32,
  sheet : String,
  address : String,
  text : String,
  start : Int32,
  end : Int32,
  patch : CellFormat?,
  accept_warnings~ : Bool = false,
  date~ : String? = None,
) -> Json raise @failure.Failure {
  self.with_command_date(revision, date, () => {
    let index = self.sheet_index(sheet)
    let current = self.sheets[index]
    let address = Address::parse(address)
    let key = address.name()
    let reason = self.cell_edit_reason(current, address)
    guard reason.is_empty() || reason == rich_cell_reason else {
      @failure.reject("protected-content", reason)
    }
    guard text.length() <= 32767 &&
      start >= 0 &&
      end >= start &&
      end <= text.length() &&
      text.get_view(start~, end~) is Some(_) else {
      @failure.reject(
        "invalid-operation", "Rich text selection must be within the cell at UTF-16 boundaries",
      )
    }
    if patch is Some(patch) {
      patch.validate()
      guard start < end && patch == rich_format_fields(patch) else {
        @failure.reject(
          "invalid-operation", "Rich text selection requires a nonempty font-only format range",
        )
      }
    }
    let original = current.cells.get(key)
    guard original.bind(cell => cell.formula) is None else {
      @failure.reject(
        "invalid-operation", "Formula cells cannot contain rich text",
      )
    }
    let tree = Tree::new(current.document)
    let old = original.map(cell => cell.value.display()).unwrap_or("")
    let runs = if reason == rich_cell_reason {
      current.check_rich_cell(tree, key)
      let work = self.formula_work()
      let sources = self.rich_text_sources(current, [address], work)
      guard sources.get(key) is Some((source, root)) else {
        @failure.reject("protected-content", "Rich text source is unavailable")
      }
      let runs = read_editable_rich_runs(source, root, work)
      guard runs.map(run => run.text).join("") == old else {
        @failure.reject(
          "protected-content", "Rich text contains unsupported string properties",
        )
      }
      runs
    } else {
      [plain_rich_run(old)]
    }
    if old == text && patch is None {
      return self.query()
    }
    let runs = rich_replacement(runs, old, text)
    let runs = if patch is Some(patch) {
      stitch_rich_runs(
        rich_run_slice(runs, 0, start) +
        rich_run_slice(runs, start, end).map(run => rich_format_run(run, patch)) +
        rich_run_slice(runs, end, text.length()),
      )
    } else {
      runs
    }
    guard runs.length() <= 4096 else {
      @failure.reject("limit-exceeded", "Rich text run count exceeds budget")
    }
    let value : CellContent = {
      value: if text.is_empty() {
        Blank
      } else {
        Text(text)
      },
      formula: None,
      keep_shared: false,
    }
    let fragment = current.cell_xml(
      tree,
      address,
      value,
      rich=if runs.is_empty() { None } else { Some(runs) },
    )
    self.commit_cells(
      Map([(index, Map([(key, value)]))]),
      (sheet, address.singleton()),
      accept_warnings~,
      fragments=Map([(index, Map([(key, fragment)]))]),
      preserve_selection=self.selection.0 == sheet,
    )
  })
}

///|
fn rich_format_fields(format : CellFormat) -> CellFormat {
  CellFormat::new(
    family=format.family,
    size=format.size,
    bold=format.bold,
    italic=format.italic,
    underline=format.underline,
    strike=format.strike,
    script=format.script,
    color=format.color,
  )
}
