///|
pub const ConditionalRangeUnits : Int32 = 262144

///|
pub const ConditionalTextUnits : Int32 = 8192

///|
pub const ConditionalRuleCount : Int32 = 4096

///|
priv struct ConditionalRule {
  node : Int32
  container : Int32
  ranges : Array[Range]
  anchor : Address
  kind : String
  operator : String
  formulas : Array[String]
  priority : Int32
  stop : Bool
  style : CellFormat
  stops : Array[ConditionalStop]
  bar : DataBar?
  icons : IconSet?
  rank : ConditionalRank?
  average : ConditionalAverage?
  text : String?
  timePeriod : String?
  dateInterval : (Double, Double)?
}

///|
priv struct ConditionalRules {
  table_styles : TableStyles
  rules : Array[ConditionalRule]
  reason : String
  scales : ConditionalMemo[Array[Double]]
  duplicates : ConditionalMemo[Map[String, Bool]]
}

///|
fn Session::conditional_rules(
  self : Session,
  current : Sheet,
  index : Int32,
  sheets : Array[Sheet],
  work : FormulaWork,
  parts~ : Map[String, @xml.Document] = self.parts,
) -> ConditionalRules raise @failure.Failure {
  let table_styles = self.table_styles(current, work, parts)
  if !current.has_conditional_markup {
    return {
      rules: [],
      table_styles,
      reason: "",
      scales: ConditionalMemo::new(),
      duplicates: ConditionalMemo::new(),
    }
  }
  try {
    let tree = Tree::sheet_metadata(self.sparse_metadata_doc(current), [
      "conditionalFormatting", "extLst",
    ])
    let rules : Array[ConditionalRule] = []
    let priorities : Map[Int32, Bool] = Map([])
    let styles : Map[Int32, CellFormat] = Map([])
    let mut differential : Tree? = None
    let mut nodes : Array[@xml.Node] = []
    for container in conditional_containers(tree, work) {
      let extended = container.uri == sparkline_uri
      if !extended {
        conditional_node(tree, container, ["sqref", "pivot"], ["cfRule"])
      }
      guard !flag(container, "pivot") else {
        @failure.reject(
          "protected-content", "Pivot conditional formatting is unsupported",
        )
      }
      let children = tree.children.get(container.id).unwrap_or([])
      let source = if extended {
        children.iter().find_first(n => n.name == "sqref").unwrap().text
      } else {
        container.attribute("sqref").unwrap_or("")
      }
      guard source.length() <= ConditionalRangeUnits else {
        @failure.reject(
          "limit-exceeded", "Conditional ranges exceed source budget",
        )
      }
      work.spend(amount=source.length())
      let ranges = clear_rule_ranges(source)
      let anchor = rule_anchor(ranges, true)
      for node in children.filter(n => n.name == "cfRule") {
        work.spend()
        guard rules.length() < ConditionalRuleCount else {
          @failure.reject(
            "limit-exceeded", "Conditional rule count exceeds 4096",
          )
        }
        let kind = node.attribute("type").unwrap_or("")
        if extended {
          extended_conditional_rule(tree, node)
        } else {
          let inactive = node.attributes
            .iter()
            .filter_map(attribute => {
              if attribute.uri.is_empty() &&
                (
                  (
                    ["aboveAverage", "equalAverage", "bottom", "percent"].contains(
                      attribute.name,
                    ) &&
                    ["0", "false"].contains(attribute.value)
                  ) ||
                  (attribute.name == "rank" && attribute.value == "0") ||
                  (attribute.name == "text" && attribute.value.is_empty())
                ) {
                Some(attribute.name)
              } else {
                None
              }
            })
            .to_array()
          conditional_node(
            tree,
            node,
            ["type", "operator", "priority", "stopIfTrue", "dxfId"] +
            inactive +
            (if kind == "top10" {
              ["rank", "percent", "bottom"]
            } else if kind == "aboveAverage" {
              ["aboveAverage", "equalAverage", "stdDev"]
            } else if conditional_text_kind(kind) {
              ["text"]
            } else if kind == "timePeriod" {
              ["timePeriod"]
            } else {
              []
            }),
            ["formula", "colorScale", "dataBar", "iconSet"],
          )
        }
        let operator = node.attribute("operator").unwrap_or("")
        guard (
            [
              "expression", "colorScale", "dataBar", "iconSet", "top10", "aboveAverage",
              "duplicateValues", "uniqueValues", "timePeriod",
            ].contains(kind) &&
            operator.is_empty()
          ) ||
          (conditional_predicate_kind(kind) && operator.is_empty()) ||
          (
            conditional_text_kind(kind) &&
            (
              operator.is_empty() ||
              operator ==
              (if kind == "notContainsText" { "notContains" } else { kind })
            )
          ) ||
          (
            kind == "cellIs" &&
            [
              "between", "notBetween", "equal", "notEqual", "greaterThan", "greaterThanOrEqual",
              "lessThan", "lessThanOrEqual",
            ].contains(operator)
          ) else {
          @failure.reject(
            "protected-content",
            "Unsupported conditional formatting rule: " + kind,
          )
        }
        let priority = natural(
          node.attribute("priority").unwrap_or(""),
          2147483647,
        )
        guard priority > 0 && !priorities.contains(priority) else {
          @failure.reject(
            "malformed-xlsx", "Invalid or duplicate conditional priority",
          )
        }
        priorities[priority] = true
        let formulas = (if extended {
          tree.children.get(node.id).unwrap_or([]).filter(n => n.name == "f")
        } else {
          tree.all(node.id, "formula")
        }).map(formula => {
          conditional_node(
            tree,
            formula,
            [],
            [],
            uri=if extended { sparkline_formula_uri } else { spreadsheet_uri },
          )
          guard !formula.text.is_empty() &&
            formula.text.length() <= FormulaSourceUnits else {
            @failure.reject(
              "protected-content", "Invalid conditional formula length",
            )
          }
          if conditional_predicate_kind(kind) ||
            conditional_text_kind(kind) ||
            kind == "timePeriod" {
            // Built-in predicates own their meaning; the formula is an interoperability cache.
            work.spend(amount=formula.text.length())
          } else {
            ignore(
              rule_expression(formula.text, anchor, anchor, sheets, index, work),
            )
          }
          formula.text
        })
        guard (if conditional_predicate_kind(kind) ||
          conditional_text_kind(kind) ||
          kind == "timePeriod" {
          formulas.length() <= 1
        } else {
          formulas.length() ==
          (if [
              "colorScale", "dataBar", "iconSet", "top10", "aboveAverage", "duplicateValues",
              "uniqueValues",
            ].contains(kind) {
            0
          } else if operator == "between" || operator == "notBetween" {
            2
          } else {
            1
          })
        }) else {
          @failure.reject("malformed-xlsx", "Invalid conditional formula count")
        }
        let mut style = CellFormat::new()
        let scale = tree.one(node.id, "colorScale")
        let bar = tree.one(node.id, "dataBar")
        let icons = tree.one(node.id, "iconSet")
        guard (kind == "iconSet") == (icons is Some(_)) else {
          @failure.reject("malformed-xlsx", "Mismatched conditional icon set")
        }
        let icons = icons.map(icons => {
          guard node.attribute("dxfId") is None && !flag(node, "stopIfTrue") else {
            @failure.reject(
              "protected-content", "Icon set differential or stop flags are unsupported",
            )
          }
          read_conditional_icons(tree, icons, anchor, sheets, index, work)
        })
        guard (kind == "dataBar") == (bar is Some(_)) else {
          @failure.reject("malformed-xlsx", "Mismatched conditional data bar")
        }
        let bar = bar.map(bar => {
          guard node.attribute("dxfId") is None && !flag(node, "stopIfTrue") else {
            @failure.reject(
              "protected-content", "Data bar differential or stop flags are unsupported",
            )
          }
          read_conditional_bar(
            tree,
            bar,
            self.theme,
            anchor,
            sheets,
            index,
            work,
          )
        })
        guard (kind == "colorScale") == (scale is Some(_)) else {
          @failure.reject(
            "malformed-xlsx", "Mismatched conditional color scale",
          )
        }
        let stops = if scale is Some(scale) {
          guard node.attribute("dxfId") is None && !flag(node, "stopIfTrue") else {
            @failure.reject(
              "protected-content", "Color scale differential or stop flags are unsupported",
            )
          }
          read_conditional_scale(
            tree,
            scale,
            self.theme,
            anchor,
            sheets,
            index,
            work,
          )
        } else {
          []
        }
        if node.attribute("dxfId") is Some(raw) {
          let id = natural(raw, 4095)
          if styles.get(id) is Some(cached) {
            style = cached
          } else {
            if differential is None {
              guard self.styles_part(parts) is Some(part) else {
                @failure.reject(
                  "malformed-xlsx", "Missing conditional styles part",
                )
              }
              let source = Tree::new(
                parts.get(part).unwrap_or_else(() => self.opc.xml(part)),
              )
              let root = source.root("styleSheet")
              nodes = source
                .one(root.id, "dxfs")
                .map(parent => {
                  conditional_node(source, parent, ["count"], ["dxf"])
                  source.all(parent.id, "dxf")
                })
                .unwrap_or([])
              guard nodes.length() <= 4096 else {
                @failure.reject(
                  "limit-exceeded", "Conditional styles exceed 4096",
                )
              }
              differential = Some(source)
            }
            guard nodes.get(id) is Some(dxf) else {
              @failure.reject("malformed-xlsx", "Missing conditional style")
            }
            style = conditional_style(differential.unwrap(), dxf, self.theme)
            styles[id] = style
          }
        }
        if extended {
          let inline = tree.children
            .get(node.id)
            .unwrap_or([])
            .filter(n => n.name == "dxf")
          guard inline.length() <= 1 else {
            @failure.reject("malformed-xlsx", "Duplicate conditional style")
          }
          if inline.get(0) is Some(dxf) {
            style = conditional_style(tree, dxf, self.theme, extended=true)
          }
        }
        rules.push({
          node: node.id,
          container: container.id,
          ranges,
          anchor,
          kind,
          operator,
          formulas,
          timePeriod: if kind == "timePeriod" {
            node.attribute("timePeriod")
          } else {
            None
          },
          dateInterval: if kind == "timePeriod" {
            Some(
              self.conditional_date_interval(
                node.attribute("timePeriod").unwrap_or(""),
              ),
            )
          } else {
            None
          },
          text: if conditional_text_kind(kind) {
            guard node.attribute("text") is Some(text) &&
              text.length() <= ConditionalTextUnits else {
              @failure.reject(
                "protected-content", "Conditional text operand is required",
              )
            }
            work.spend(amount=text.length())
            Some(text)
          } else {
            None
          },
          priority,
          style,
          stops,
          bar,
          icons,
          rank: if kind == "top10" {
            let rank : ConditionalRank = {
              rank: natural(node.attribute("rank").unwrap_or("10"), 1000),
              percent: flag(node, "percent"),
              bottom: flag(node, "bottom"),
            }
            rank.check()
            Some(rank)
          } else {
            None
          },
          average: if kind == "aboveAverage" {
            let average : ConditionalAverage = {
              above: flag(node, "aboveAverage", fallback=true),
              equal: flag(node, "equalAverage"),
              stdDev: natural(node.attribute("stdDev").unwrap_or("0"), 3),
            }
            average.check()
            Some(average)
          } else {
            None
          },
          stop: flag(node, "stopIfTrue"),
        })
      }
    }
    rules.sort_by((a, b) => a.priority.compare(b.priority))
    {
      rules,
      table_styles,
      reason: "",
      scales: ConditionalMemo::new(),
      duplicates: ConditionalMemo::new(),
    }
  } catch {
    @failure.Failure(code~, message~, ..) if code != "limit-exceeded" =>
      {
        rules: [],
        table_styles,
        reason: message,
        scales: ConditionalMemo::new(),
        duplicates: ConditionalMemo::new(),
      }
    error => raise error
  }
}

///|
fn conditional_compare(operator : String, value : Value, first : Value) -> Bool {
  // cellIs keeps numbers, text and booleans distinct; blank is zero or empty text.
  let equal = match (value, first) {
    (Blank | Text(""), Number(number)) => number == 0
    (Blank | Text(""), Text(text)) => text.is_empty()
    (Number(a), Number(b)) => a == b
    (Text(a), Text(b)) => a.to_lower() == b.to_lower()
    (Boolean(a), Boolean(b)) => a == b
    _ => false
  }
  let greater = match (value, first) {
    (Blank | Text(""), Number(number)) => 0.0 > number
    (Blank | Text(""), Text(text)) => "".compare(text.to_lower()) > 0
    (Number(a), Number(b)) => a > b
    (_, Number(_)) => true
    (Text(a), Text(b)) => a.to_lower().compare(b.to_lower()) > 0
    (Boolean(_), Text(_)) => true
    (Boolean(a), Boolean(b)) => a && !b
    _ => false
  }
  match operator {
    "equal" => equal
    "notEqual" => !equal
    "greaterThan" => greater
    "greaterThanOrEqual" => greater || equal
    "lessThan" => !(greater || equal)
    _ => !greater
  }
}

///|
fn ConditionalRules::applied(
  self : ConditionalRules,
  source : CellStyle,
  address : Address,
  sheets : Array[Sheet],
  index : Int32,
  values : Map[(Int32, Address), Value],
  work : FormulaWork,
) -> CellStyle raise @failure.Failure {
  let source = self.table_styles.applied(source, sheets[index], address)
  work.spend(
    amount=self.table_styles.tables.length() + self.table_styles.pivots.length(),
  )
  try {
    guard self.reason.is_empty() else {
      return { ..source, diagnostic: self.reason, }
    }
    let matched : Array[CellFormat] = []
    let mut bar : ConditionalBar? = None
    let mut icon : ConditionalIcon? = None
    for rule in self.rules {
      work.spend()
      if !rule.ranges.any(range => {
          work.spend()
          range.contains(address)
        }) {
        continue
      }
      work.origin = address
      if rule.dateInterval is Some((start, end)) {
        if conditional_date_value(
            calculated_cell(sheets, values, index, address),
            work,
          )
          is Some(value) &&
          value >= start &&
          value < end {
          matched.push(rule.style)
          if rule.stop {
            break
          }
        }
        continue
      }
      if rule.text is Some(text) {
        if conditional_text_match(
            rule.kind,
            text,
            calculated_cell(sheets, values, index, address),
            work,
          ) {
          matched.push(rule.style)
          if rule.stop {
            break
          }
        }
        continue
      }
      if conditional_predicate(
          rule.kind,
          calculated_cell(sheets, values, index, address),
          work,
        )
        is Some(accepted) {
        if accepted {
          matched.push(rule.style)
          if rule.stop {
            break
          }
        }
        continue
      }
      if rule.kind == "dataBar" {
        if bar is None {
          bar = self.data_bar(rule, address, sheets, index, values, work)
        }
        continue
      }
      if rule.kind == "iconSet" {
        if icon is None {
          icon = self.icon(rule, address, sheets, index, values, work)
        }
        continue
      }
      if rule.kind == "colorScale" {
        if self.scale_fill(rule, address, sheets, index, values, work)
          is Some(color) {
          matched.push(CellFormat::new(fill=Some(color)))
        }
        continue
      }
      if rule.kind == "top10" || rule.kind == "aboveAverage" {
        if self.statistical_match(rule, address, sheets, index, values, work) {
          matched.push(rule.style)
          if rule.stop {
            break
          }
        }
        continue
      }
      if rule.kind == "duplicateValues" || rule.kind == "uniqueValues" {
        if self.duplicate_match(rule, address, sheets, index, values, work) {
          matched.push(rule.style)
          if rule.stop {
            break
          }
        }
        continue
      }
      let first = rule_expression(
        rule.formulas[0],
        rule.anchor,
        address,
        sheets,
        index,
        work,
      ).evaluate(sheets, index, values, work, 0)
      if first is Error(_) {
        continue
      }
      let accepted = if rule.kind == "expression" {
        logical_value(first) == Boolean(true)
      } else {
        let actual = calculated_cell(sheets, values, index, address)
        if actual is Error(_) {
          continue
        }
        if rule.operator == "between" || rule.operator == "notBetween" {
          let second = rule_expression(
            rule.formulas[1],
            rule.anchor,
            address,
            sheets,
            index,
            work,
          ).evaluate(sheets, index, values, work, 0)
          if second is Error(_) {
            continue
          }
          let inside = conditional_compare("greaterThanOrEqual", actual, first) &&
            conditional_compare("lessThanOrEqual", actual, second)
          if rule.operator == "between" {
            inside
          } else {
            !inside
          }
        } else {
          conditional_compare(rule.operator, actual, first)
        }
      }
      if accepted {
        matched.push(rule.style)
        if rule.stop {
          break
        }
      }
    }
    let mut result = source
    // Apply the highest priority last, preserving non-conflicting lower properties.
    for style in matched.rev() {
      result = style.applied(result)
      let priorities = result.border_priority.copy()
      for side, patch in [style.left, style.right, style.top, style.bottom] {
        if patch is Some(_) {
          priorities[side] = 2
        }
      }
      result = { ..result, border_priority: priorities, }
    }
    { ..result, bar, icon, }
  } catch {
    @failure.Failure(code~, message~, ..) if code != "limit-exceeded" =>
      { ..source, diagnostic: message, }
    error => raise error
  }
}
