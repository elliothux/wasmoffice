///|
fn validation_nodes(tree : Tree) -> Array[@xml.Node] raise @failure.Failure {
  for node in tree.document.nodes() {
    guard !(["dataValidation", "dataValidations"].contains(node.name) &&
      node.uri != spreadsheet_uri) else {
      @failure.reject(
        "protected-content", "Extended data validation requires editing support",
      )
    }
  }
  guard tree.one(tree.sheet_root().id, "dataValidations") is Some(container) else {
    return []
  }
  guard container.attributes.all(a => {
    a.uri.is_empty() &&
    ["count", "disablePrompts", "xWindow", "yWindow"].contains(a.name)
  }) else {
    @failure.reject(
      "protected-content", "Unknown data validation container properties",
    )
  }
  let children = tree.children.get(container.id).unwrap_or([])
  guard children.length() <= 4096 &&
    children.all(n => n.uri == spreadsheet_uri && n.name == "dataValidation") else {
    @failure.reject(
      "protected-content", "Unknown or excessive data validations",
    )
  }
  children
}

///|
fn Sheet::validation_at(
  sheet : Sheet,
  target : Range,
  tree~ : Tree = Tree::new(sheet.document),
) -> (DataValidation?, Bool) raise @failure.Failure {
  if !sheet.has_validation_markup {
    return (None, false)
  }
  let nodes = validation_nodes(tree)
  let anchor : Address = { row: target.top, column: target.left, }
  let mut selected : DataValidation? = None
  for node in nodes {
    let ranges = clear_rule_ranges(node.attribute("sqref").unwrap_or(""))
    if ranges.any(r => r.contains(anchor)) {
      selected = Some(
        validation_settings(tree, node).at(rule_anchor(ranges, false), anchor),
      )
      break
    }
  }
  let mut remaining = [target]
  let mut mixed = false
  let mut work = 1048576
  for node in nodes {
    let ranges = clear_rule_ranges(node.attribute("sqref").unwrap_or(""))
    let mut settings : DataValidation? = None
    for range in ranges {
      let next = []
      for piece in remaining {
        work -= 1
        guard work >= 0 else {
          @failure.reject(
            "limit-exceeded", "Validation query exceeds range work budget",
          )
        }
        if piece.intersects(range) {
          if settings is None {
            settings = Some(
              validation_settings(tree, node).at(
                rule_anchor(ranges, false),
                anchor,
              ),
            )
          }
          if settings != selected {
            mixed = true
          }
        }
        next.append(piece.without(range))
        guard next.length() <= 4096 else {
          @failure.reject(
            "limit-exceeded", "Validation query fragments exceed budget",
          )
        }
      }
      remaining = next
    }
    if remaining.is_empty() {
      break
    }
  }
  if !remaining.is_empty() && selected is Some(_) {
    mixed = true
  }
  (selected, mixed)
}

///|
fn Session::validation_reason(
  self : Session,
  sheet : Sheet,
  target : Range,
  tree? : Tree,
) -> String {
  let reason = self.dimension_reason(sheet)
  if !reason.is_empty() {
    return reason
  }
  if !sheet.has_validation_markup {
    return ""
  }
  try {
    let tree = tree.unwrap_or_else(() => Tree::new(sheet.document))
    let nodes = validation_nodes(tree)
    if tree.one(tree.root("worksheet").id, "dataValidations") is Some(container) {
      let source = tree.document.source()[container.start:container.end]
      if source.contains("<!--") || source.contains("<?") {
        return "Retained data validation markup is protected"
      }
    }
    for node in nodes {
      let ranges = clear_rule_ranges(node.attribute("sqref").unwrap_or(""))
      if ranges.any(r => r.intersects(target)) {
        let settings = validation_settings(tree, node)
        settings.check_metadata()
        if !["noControl", ""].contains(node.attribute("imeMode").unwrap_or("")) {
          return "Validation input method settings are protected"
        }
      }
    }
    ""
  } catch {
    @failure.Failure(message~, ..) => message
  }
}

///|
fn Session::validation_query(
  self : Session,
  sheet : Int32,
  target : Range,
  tree : Tree,
) -> QueryValidation {
  let current = self.sheets[sheet]
  let reason = self.validation_reason(current, target, tree~)
  let (rule, mixed, reason) = try {
    let (rule, mixed) = current.validation_at(target, tree~)
    if rule is Some(rule) {
      rule.check_metadata()
    }
    (rule, mixed, reason)
  } catch {
    @failure.Failure(message~, ..) => (None, true, message)
  }
  let (options, options_reason) = if rule is Some(rule) &&
    rule.kind == "list" &&
    !mixed {
    (self.validation_options(sheet, target, rule).map(Value::display), "") catch {
      @failure.Failure(message~, ..) => ([], message)
    }
  } else {
    ([], "")
  }
  let prompt_visible = rule.map(r => r.showInputMessage).unwrap_or(false) &&
    (try
      !tree
      .one(tree.root("worksheet").id, "dataValidations")
      .map(n => flag(n, "disablePrompts"))
      .unwrap_or(false)
    catch {
      @failure.Failure(..) => false
    })
  {
    rule: { value: rule, },
    mixed,
    readOnlyReason: reason,
    options,
    optionsReason: options_reason,
    promptVisible: prompt_visible,
  }
}
