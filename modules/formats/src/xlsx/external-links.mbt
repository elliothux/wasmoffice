///|
priv struct ExternalLink {
  name : String
  sheets : Array[String]
  cells : Map[(String, Address), Value]
  definitions : Map[(String?, String), String]
}

///|
priv struct ExternalWorkbook {
  sheets : Array[Sheet]
  calculations : Map[(Int32, Address), Value]
  names : NamedDefinitions
  date1904 : Bool
  bytes : Int32
}

///|
fn read_external_links(
  workbook : Tree,
  opc : @opc.Package,
  relationships : ReadOnlyArray[@opc.Relationship],
  main : String,
  relationship_namespace : String,
) -> Array[ExternalLink] raise @failure.Failure {
  let root = workbook.root("workbook")
  guard workbook.one(root.id, "externalReferences") is Some(parent) else {
    return []
  }
  let result = []
  let mut work = 0
  for item in workbook.all(parent.id, "externalReference") {
    guard result.length() < 256 else {
      @failure.reject(
        "limit-exceeded", "Workbook external link count exceeds budget",
      )
    }
    let id = item.attribute("id", uri=relationship_namespace).unwrap_or("")
    guard relationships
      .iter()
      .find_first(rel => rel.owner == main && rel.id == id)
      is Some(rel) &&
      !rel.external &&
      rel.kind == relationship_namespace + "/externalLink" else {
      @failure.reject(
        "malformed-xlsx", "Invalid workbook external link relationship",
      )
    }
    let tree = Tree::new(opc.xml(rel.target))
    let root = tree.root("externalLink")
    let cells = Map([])
    let sheets = []
    let definitions = Map([])
    let mut name = ""
    if tree.one(root.id, "externalBook") is Some(book) {
      let id = book.attribute("id", uri=relationship_namespace).unwrap_or("")
      if relationships
        .iter()
        .find_first(link => link.owner == rel.target && link.id == id)
        is Some(link) &&
        link.external &&
        link.kind == relationship_namespace + "/externalLinkPath" {
        name = external_leaf(link.target)
      }
      if tree.one(book.id, "sheetNames") is Some(names) {
        for sheet in tree.all(names.id, "sheetName") {
          guard sheets.length() < WorksheetCount else {
            @failure.reject(
              "limit-exceeded", "External workbook sheet count exceeds budget",
            )
          }
          sheets.push(sheet.attribute("val").unwrap_or("").to_lower())
        }
      }
      if tree.one(book.id, "definedNames") is Some(names) {
        for node in tree.all(names.id, "definedName") {
          let key = node.attribute("name").unwrap_or("").to_upper()
          let sheet = node
            .attribute("sheetId")
            .bind(id => sheets.get(natural(id, WorksheetCount - 1)))
          if node.attribute("refersTo") is Some(source) && name_identifier(key) {
            work += source.length() + key.length()
            definitions[(sheet, key)] = source
          }
        }
      }
      if tree.one(book.id, "sheetDataSet") is Some(dataset) {
        for sheet in tree.all(dataset.id, "sheetData") {
          let index = natural(
            sheet.attribute("sheetId").unwrap_or(""),
            WorksheetCount - 1,
          )
          guard sheets.get(index) is Some(sheet_name) else {
            @failure.reject(
              "malformed-xlsx", "External cache refers to an unknown worksheet",
            )
          }
          for row in tree.all(sheet.id, "row") {
            for cell in tree.all(row.id, "cell") {
              let address = Address::parse(cell.attribute("r").unwrap_or(""))
              let raw = tree.one(cell.id, "v").map(node => node.text)
              work += 1 + raw.map(text => text.length()).unwrap_or(0)
              guard work <= 1048576 && cells.length() < 100000 else {
                @failure.reject(
                  "limit-exceeded", "External cache exceeds formula work budget",
                )
              }
              if raw is Some(raw) {
                let value : Value = match cell.attribute("t").unwrap_or("n") {
                  "n" => Number(number(raw))
                  "b" => Boolean(raw == "1")
                  "str" => Text(decode_text(raw))
                  "e" => Error(raw)
                  _ => Error("#REF!")
                }
                cells[(sheet_name, address)] = value
              }
            }
          }
        }
      }
    }
    guard work <= 1048576 else {
      @failure.reject(
        "limit-exceeded", "External cache exceeds formula work budget",
      )
    }
    result.push({ name, sheets, cells, definitions, })
  }
  result
}

///|
fn ExternalQualifier::cached(
  self : ExternalQualifier,
  links : Array[ExternalLink],
) -> ExternalLink? {
  if !self.book.is_empty() && self.book.iter().all(c => c >= '0' && c <= '9') {
    let index = @string.parse_int(self.book) catch { _ => return None }
    return links.get(index - 1)
  }
  let matching = links.filter(link => {
    link.name.to_lower() == self.book.to_lower()
  })
  if matching is [link] {
    Some(link)
  } else {
    None
  }
}

///|
fn external_value(
  qualifier : ExternalQualifier,
  reference : Expression,
  work : FormulaWork,
  depth : Int32,
) -> FormulaValue raise @failure.Failure {
  let scratch = work.names.scratch
  let key = qualifier.key(scratch.external_links)
  let sheet = qualifier.sheet.map(String::to_lower)
  if scratch.external_bindings.get(key) is Some(source) {
    let sheet_index = if sheet is Some(sheet) {
      source.sheets.search_by(item => item.name.to_lower() == sheet)
    } else {
      Some(0)
    }
    guard sheet_index is Some(index) && !source.sheets[index].is_chart() else {
      return Scalar(Error("#REF!"))
    }
    let subwork = {
      ..work,
      date1904: source.date1904,
      names: { ..source.names, scratch: FormulaScratch::new(), },
    }
    let before = subwork.remaining
    defer work.spend(amount=before - subwork.remaining)
    let context = {
      sheets: source.sheets,
      sheet: index,
      values: source.calculations,
      work: subwork,
    }
    if sheet is None && reference is Named(_, name) {
      if source.names.sources.get((-1, name.to_upper())) is Some(formula) {
        let expression = parse_formula(
          formula.strip_prefix("=").unwrap_or(formula[:]).to_owned(),
        )
        return expression.evaluate_value(context, depth + 1)
      }
      return Scalar(Error("#REF!"))
    }
    let result = reference.evaluate_value(context, depth + 1)
    return if result is Scalar(Error("#NAME?")) {
      Scalar(Error("#REF!"))
    } else {
      result
    }
  }
  guard qualifier.cached(scratch.external_links) is Some(link) else {
    return Scalar(Error("#REF!"))
  }
  let (sheet, reference) = if reference is Named(_, name) {
    guard link.definitions.get((sheet, name.to_upper())) is Some(formula) else {
      return Scalar(Error("#REF!"))
    }
    let expression = parse_formula(
      formula.strip_prefix("=").unwrap_or(formula[:]).to_owned(),
    )
    if expression is Reference(target, start, end) {
      (target.map(String::to_lower), Expression::Reference(None, start, end))
    } else {
      return Scalar(Error("#REF!"))
    }
  } else {
    (sheet, reference)
  }
  guard sheet is Some(sheet) &&
    link.sheets.contains(sheet) &&
    reference is Reference(_, first, last) else {
    return Scalar(Error("#REF!"))
  }
  if last is None {
    return Scalar(
      link.cells.get((sheet, first.address)).unwrap_or(Error("#REF!")),
    )
  }
  let range = first.range(last.unwrap())
  FormulaArray::build(
    range.bottom - range.top + 1,
    range.right - range.left + 1,
    work,
    (r, c) => {
      link.cells
      .get((sheet, { row: range.top + r, column: range.left + c, }))
      .unwrap_or(Error("#REF!"))
    },
  )
}

///|
pub const ExternalWorkbookBytes : Int32 = 4194304

///|
#derive(ToJson)
priv struct ExternalLinkStatus {
  name : String
  status : String
}

///|
fn Session::external_status(self : Session) -> Array[ExternalLinkStatus] {
  let links = self.external_links
  let keys : Map[String, String] = Map([])
  for index, link in links {
    let name = if link.name.is_empty() {
      (index + 1).to_string()
    } else {
      link.name
    }
    keys[name.to_lower()] = name
  }
  if self.calculation is Some(calculation) {
    for key in calculation.external_uses.keys() {
      if !keys.contains(key) {
        keys[key] = key
      }
    }
  }
  keys
  .iter()
  .map(entry => {
    let key = entry.0
    let status = if self.external_bindings.contains(key) {
      "bound"
    } else if links.any(link => {
        link.name.to_lower() == key && !link.cells.is_empty()
      }) {
      "cached"
    } else {
      "missing"
    }
    ExternalLinkStatus::{ name: entry.1, status, }
  })
  .to_array()
}

///|
/// Bind trusted XLSX bytes to a workbook identity that this workbook references.
/// Pass None to remove a binding and return to the embedded cache.
pub fn Session::bind_external_workbook(
  self : Session,
  revision : Int32,
  name : String,
  bytes : Bytes?,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  guard self.read_only.is_empty() else {
    @failure.reject("protected-content", self.read_only)
  }
  let key = name.to_lower()
  let link_count = self.external_links
    .filter(link => link.name.to_lower() == key)
    .length()
  guard self.calculation is Some(previous) &&
    name.length() <= 255 &&
    key.has_suffix(".xlsx") &&
    external_leaf(name) == name &&
    !name.contains("[") &&
    !name.contains("]") &&
    !name.contains(":") &&
    link_count <= 1 &&
    (link_count == 1 || previous.external_uses.contains(key)) else {
    @failure.reject(
      "invalid-operation", "External workbook identity is absent or ambiguous",
    )
  }
  let bindings = self.external_bindings.copy()
  if bytes is Some(bytes) {
    let bytes_used = bindings
      .iter()
      .fold(init=0, (sum, pair) => {
        sum + (if pair.0 == key { 0 } else { pair.1.bytes })
      })
    guard bytes.length() <= ExternalWorkbookBytes - bytes_used else {
      @failure.reject(
        "limit-exceeded", "External workbook binding exceeds byte budget",
      )
    }
    let source = Session::open(bytes, {
      ..self.budget,
      entry_bytes: self.budget.entry_bytes.min(ExternalWorkbookBytes.to_int64()),
      retained_bytes: self.budget.retained_bytes.min(ExternalWorkbookBytes),
      total_bytes: self.budget.total_bytes.min(ExternalWorkbookBytes.to_int64()),
    })
    defer source.close()
    guard source.read_only.is_empty() &&
      !source.workbook_protection_query().locked &&
      source.sheets.all(sheet => !sheet.locked) &&
      source.calculation is Some(calc) &&
      calc.uncomputed.is_empty() &&
      calc.external_uses.is_empty() else {
      @failure.reject(
        "protected-content", "External workbook must be readable and self-contained",
      )
    }
    bindings[key] = {
      sheets: source.sheets.copy(),
      calculations: calc.values,
      names: calc.names,
      date1904: source.date1904,
      bytes: bytes.length(),
    }
  } else {
    guard bindings.contains(key) else { return self.query() }
    bindings.remove(key)
  }
  let changed = previous.external_uses
    .get(key)
    .unwrap_or([])
    .map(pair => (pair.0, pair.1.singleton()))
  let context = { ..self, external_bindings: bindings, }
  let sheets = self.sheets.copy()
  let calculation = context.calculate(
    sheets,
    Some(previous),
    changed,
    self.workbook,
    reuse_graph=true,
  )
  let edits = self.cache_edits(sheets, calculation)
  let history_bytes = self.external_bindings
    .get(key)
    .map(source => source.bytes)
    .unwrap_or(0)
    .to_int64() +
    bindings.get(key).map(source => source.bytes).unwrap_or(0).to_int64()
  self.commit(
    sheets,
    self.workbook,
    calculation,
    edits,
    self.selection,
    preserve_selection=true,
    external_bindings=bindings,
    external_history_bytes=history_bytes,
  )
  self.query()
}
