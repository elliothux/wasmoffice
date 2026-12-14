///|
fn running_field_code(instruction : String) -> String raise @failure.Failure {
  guard instruction.length() <= 256 else {
    @failure.reject("limit-exceeded", "Running field instruction is too long")
  }
  if instruction.trim().has_prefix("=") {
    return "TABLEFORMULA:" + instruction.trim().to_owned()
  }
  let tokens = instruction
    .replace_all(old="\t", new=" ")
    .split(" ")
    .filter(token => !token.is_empty())
    .map(token => token.to_owned())
    .collect()
  if tokens.length() >= 1 && tokens[0].to_upper() == "CITATION" {
    // Imported unbound citations retain their cached error; citation commands stay strict.
    if tokens.length() == 1 {
      return "CITATION:"
    }
    return citation_code(instruction)
  }
  if tokens.length() >= 2 && tokens[0].to_upper() == "STYLEREF" {
    if cached_style_reference(instruction) {
      return "STYLEREF:stored"
    }
    return chapter_reference_code(instruction)
  }
  if tokens.length() >= 2 && tokens[0].to_upper() == "NOTEREF" {
    return note_reference_code(instruction)
  }
  if tokens.length() >= 2 && tokens[0].to_upper() == "REF" {
    return text_reference_code(instruction)
  }
  if tokens.length() >= 2 && tokens[0].to_upper() == "SEQ" {
    let options = ["PAGE"]
    let mut control = ""
    let mut heading = ""
    let mut hidden = false
    for i = 2; i < tokens.length(); {
      let token = tokens[i].to_lower()
      if token == "\\h" && !hidden {
        hidden = true
        continue i + 1
      }
      if token == "\\s" && heading.is_empty() {
        guard i + 1 < tokens.length() else {
          @failure.reject(
            "unsupported-layout", "Missing sequence heading level",
          )
        }
        heading = ":heading=" + tokens[i + 1]
        continue i + 2
      }
      if ["\\c", "\\n", "\\r"].contains(token) && control.is_empty() {
        if token == "\\r" {
          guard i + 1 < tokens.length() else {
            @failure.reject("unsupported-layout", "Missing sequence restart")
          }
          control = ":restart=" + tokens[i + 1]
          continue i + 2
        }
        control = if token == "\\c" { ":repeat" } else { ":next" }
        continue i + 1
      }
      guard tokens[i] == "\\*" && i + 1 < tokens.length() else {
        @failure.reject("unsupported-layout", "Unsupported sequence switch")
      }
      options.push(tokens[i])
      options.push(tokens[i + 1])
      continue i + 2
    }
    let sequence = @layout.SequenceField::parse(
      "SEQ:" +
      tokens[1] +
      (if control == ":next" { "" } else { control }) +
      heading +
      // General formatting switches cancel the native hide switch in ONLYOFFICE.
      (if hidden && options.length() == 1 { ":hidden" } else { "" }),
    )
    let format = running_field_code(options.join(" ")).split(":").to_array()
    return {
      ..sequence,
      format: if format.length() == 2 {
        format[1].to_owned()
      } else {
        ""
      },
    }.code()
  }
  if tokens.length() >= 2 && tokens[0].to_upper() == "PAGEREF" {
    check_bookmark_name(tokens[1])
    let options = ["PAGE"]
    let mut hyperlink = false
    let mut relative = false
    let mut i = 2
    while i < tokens.length() {
      if tokens[i].to_lower() == "\\h" && !hyperlink {
        hyperlink = true
        i += 1
      } else if tokens[i].to_lower() == "\\p" && !relative {
        relative = true
        i += 1
      } else {
        guard tokens[i] == "\\*" && i + 1 < tokens.length() else {
          @failure.reject(
            "unsupported-layout", "Unsupported page reference switch",
          )
        }
        options.push(tokens[i])
        options.push(tokens[i + 1])
        i += 2
      }
    }
    let format = running_field_code(options.join(" ")).split(":").to_array()
    return @layout.PageReference::{
      bookmark: tokens[1],
      format: if format.length() == 2 {
        format[1].to_owned()
      } else {
        ""
      },
      hyperlink,
      relative,
    }.code()
  }
  guard [1, 3, 5].contains(tokens.length()) &&
    ["PAGE", "NUMPAGES"].contains(tokens[0].to_upper()) else {
    @failure.reject(
      "unsupported-layout", "Unsupported running field instruction",
    )
  }
  let mut format = ""
  let mut merge = false
  for i = 1; i < tokens.length(); i = i + 2 {
    guard tokens[i] == "\\*" else {
      @failure.reject("unsupported-layout", "Unsupported running field switch")
    }
    if tokens[i + 1].to_upper() == "MERGEFORMAT" && !merge {
      merge = true
      continue
    }
    guard format.is_empty() else {
      @failure.reject("unsupported-layout", "Duplicate running field format")
    }
    format = match tokens[i + 1] {
      "Arabic" | "ARABIC" | "arabic" => "decimal"
      "ROMAN" | "Roman" => "upperRoman"
      "roman" => "lowerRoman"
      "ALPHABETIC" => "upperLetter"
      "alphabetic" => "lowerLetter"
      _ =>
        @failure.reject(
          "unsupported-layout", "Unsupported running field format",
        )
    }
  }
  tokens[0].to_upper() + (if format.is_empty() { "" } else { ":" + format })
}

///|
fn WordTree::check_running_field_node(
  self : WordTree,
  id : Int32,
  allowed : Array[String],
) -> Unit raise @failure.Failure {
  let node = self.nodes[id]
  guard node.uri == word_uri &&
    node.attributes.all(a => a.uri == word_uri && allowed.contains(a.name)) &&
    [None, Some("0"), Some("false"), Some("off")].contains(
      node.attribute("fldLock", uri=word_uri),
    ) &&
    [
      None,
      Some("0"),
      Some("1"),
      Some("false"),
      Some("true"),
      Some("off"),
      Some("on"),
    ].contains(node.attribute("dirty", uri=word_uri)) else {
    @failure.reject("protected-content", "Extended or locked running field")
  }
}

///|
fn WordTree::check_field_text(
  self : WordTree,
  id : Int32,
) -> Unit raise @failure.Failure {
  let node = self.nodes[id]
  guard self.children[id].is_empty() &&
    node.attributes.all(a => {
      a.uri == "http://www.w3.org/XML/1998/namespace" &&
      a.name == "space" &&
      ["preserve", "default"].contains(a.value)
    }) else {
    @failure.reject("protected-content", "Extended running field text")
  }
}

///|
// Keep the first result's formatting; all remaining cached result runs are derived.
fn keep_running_field(
  fields : Map[Int32, String],
  results : Array[Int32],
  code : String,
  nodes : WordNodes,
  cache : Map[Int32, String],
) -> Unit raise @failure.Failure {
  guard !results.is_empty() else {
    @failure.reject("protected-content", "Running field has no result text")
  }
  for index, id in results {
    fields[id] = if index == 0 || code == "STYLEREF:stored" {
      code
    } else if code.has_prefix("TABLEFORMULA:") {
      "TABLEFORMULA-RESULT"
    } else {
      ""
    }
    if code.has_prefix("CITATION:") {
      cache[id] = if index == 0 {
        results.map(id => nodes[id].text).join("")
      } else {
        ""
      }
    }
  }
}

///|
priv struct ComplexField {
  begin : Int32
  mut separated : Bool
  mut instruction : String
  mut expression : String
  operands : Array[String]
  dependent : Array[(Int32, String)]
  results : Array[Int32]
  mut nested_result : Bool
}

///|
fn ComplexField::code(self : ComplexField) -> String? raise @failure.Failure {
  guard !self.nested_result && self.separated else { return None }
  match conditional_field_code(self.expression, self.operands) {
    Some(code) => Some(code)
    None => cached_field_code(self.instruction)
  }
}

///|
fn WordTree::reject_field_marker(
  self : WordTree,
  id : Int32,
  message : String,
) -> Unit raise @failure.Failure {
  let node = self.nodes[id]
  @failure.reject(
    "protected-content",
    message + " at XML offset \{node.start}",
    part=self.part,
    offset=node.start,
  )
}

///|
fn cached_field_code(instruction : String) -> String? raise @failure.Failure {
  Some(running_field_code(instruction)) catch {
    @failure.Failure(code="limit-exceeded", ..) as error => raise error
    @failure.Failure(..) => None
  }
}

///|
fn field_result_change(
  document : @xml.Document,
  node : @xml.Node,
  value : String,
) -> @xml.SourceChange? raise @failure.Failure {
  guard node.text != value else { return None }
  let source = document.source()[node.start:node.end]
  guard !source.contains("<!--") && !source.contains("<?") else {
    @failure.reject(
      "protected-content", "Opaque field result source cannot be refreshed",
    )
  }
  let text = @xml.escape_text(value)
  Some(
    if node.empty {
      {
        node: node.id,
        offset: node.opening_end - node.start - 2,
        length: 2,
        xml: ">\{text}</\{node.qualified}>",
      }
    } else {
      {
        node: node.id,
        offset: node.opening_end - node.start,
        length: node.closing_start - node.opening_end,
        xml: text,
      }
    },
  )
}

///|
fn WordTree::running_fields(
  self : WordTree,
  paragraph : Int32,
  cache~ : Map[Int32, String] = Map([]),
  dependencies~ : Map[Int32, (Int32, String)] = Map([]),
  strictRefresh~ : Bool = false,
  allowOrphanEnd~ : Bool = false,
) -> Map[Int32, String] raise @failure.Failure {
  let contents = self.contents
    .get(paragraph)
    .filter(toc => toc.reason.is_empty())
  let ignored = contents
    .map(toc => Set::from_array(toc.markers))
    .unwrap_or(Set([]))
  let fields : Map[Int32, String] = Map([])
  let citations : Set[Int32] = Set([])
  // Drawing text belongs to its own paragraph and field scope.
  for id in self.descendants(paragraph) {
    if self.nodes[id].uri == word_uri &&
      ["drawing", "pict"].contains(self.nodes[id].name) {
      for nested in self.descendants(id) {
        ignored.insert(nested)
      }
    }
  }
  for child in self.children[paragraph] {
    if self.nodes[child].uri != word_uri ||
      self.nodes[child].name != "sdt" ||
      self.content_control(child) is Some(_) {
      continue
    }
    guard citations.length() < 64 else {
      @failure.reject(
        "limit-exceeded", "Too many running fields in one paragraph",
      )
    }
    let content = self.citation_content(child)
    let nested = self.running_fields(
      content,
      cache~,
      dependencies~,
      strictRefresh~,
    )
    guard nested.values().filter(code => !code.is_empty()).to_array() is [code] &&
      code.has_prefix("CITATION:") else {
      @failure.reject(
        "protected-content", "Citation control requires one citation field",
      )
    }
    for id, code in nested {
      fields[id] = code
    }
    for id in self.descendants(child) {
      ignored.insert(id)
    }
    citations.insert(child)
  }
  for id in self.descendants(paragraph) {
    if ignored.contains(id) ||
      self.index_markers.contains(id) ||
      self.story_field_markers.contains(id) {
      continue
    }
    let node = self.nodes[id]
    if node.uri == word_uri &&
      ["fldSimple", "fldChar", "instrText"].contains(node.name) {
      let parent = self.nodes[node.parent]
      guard (node.name == "fldSimple" && parent.id == paragraph) ||
        (
          node.name != "fldSimple" &&
          parent.name == "r" &&
          parent.uri == word_uri &&
          (
            parent.parent == paragraph ||
            (
              contents is Some(_) &&
              self.nodes[parent.parent].name == "hyperlink" &&
              self.nodes[parent.parent].uri == word_uri &&
              self.nodes[parent.parent].parent == paragraph
            )
          )
        ) else {
        @failure.reject(
          "protected-content", "Nested field containers require support",
        )
      }
    }
  }
  for id in self.descendants(paragraph) {
    if self.index_markers.contains(id) && self.nodes[id].name == "t" {
      fields[id] = ""
    }
  }
  let stack : Array[ComplexField] = []
  let mut count = citations.length()
  let children : Array[Int32] = []
  for child in self.children[paragraph] {
    let node = self.nodes[child]
    if contents is Some(_) && node.uri == word_uri && node.name == "hyperlink" {
      self.check_hyperlink(child)
      children.append(self.children[child])
    } else {
      children.push(child)
    }
  }
  for child in children {
    if citations.contains(child) {
      guard stack.is_empty() else {
        @failure.reject(
          "protected-content", "Running field crosses a citation boundary",
        )
      }
      continue
    }
    if self.index_markers.contains(child) {
      continue
    }
    let node = self.nodes[child]
    if node.name == "fldSimple" && node.uri == word_uri {
      guard stack.is_empty() && node.text.trim().is_empty() else {
        @failure.reject(
          "protected-content", "Nested running fields are unsupported",
        )
      }
      self.check_running_field_node(child, ["instr", "dirty", "fldLock"])
      let code = running_field_code(
        node.attribute("instr", uri=word_uri).unwrap_or(""),
      )
      let texts : Array[Int32] = []
      for run in self.children[child] {
        guard self.nodes[run].uri == word_uri && self.nodes[run].name == "r" else {
          @failure.reject("protected-content", "Extended running field result")
        }
        for content in self.children[run] {
          let item = self.nodes[content]
          guard item.uri == word_uri && ["rPr", "t"].contains(item.name) else {
            @failure.reject(
              "protected-content", "Extended running field result",
            )
          }
          if item.name == "t" {
            self.check_field_text(content)
            texts.push(content)
          }
        }
      }
      keep_running_field(fields, texts, code, self.nodes, cache)
      count += 1
    } else if node.name == "r" && node.uri == word_uri {
      for content in self.children[child] {
        if ignored.contains(content) || self.index_markers.contains(content) {
          continue
        }
        let item = self.nodes[content]
        if item.uri != word_uri {
          continue
        }
        if self.story_field_markers.contains(content) {
          if item.name == "fldChar" {
            self.check_running_field_node(content, [
              "fldCharType", "dirty", "fldLock",
            ])
          } else {
            self.check_field_text(content)
          }
          continue
        }
        match item.name {
          "fldChar" => {
            self.check_running_field_node(content, [
              "fldCharType", "dirty", "fldLock",
            ])
            guard self.children[content].is_empty() &&
              item.text.trim().is_empty() else {
              @failure.reject(
                "protected-content", "Extended running field marker",
              )
            }
            match (stack.last(), item.attribute("fldCharType", uri=word_uri)) {
              (_, Some("begin")) => {
                guard stack.length() < 16 else {
                  @failure.reject(
                    "limit-exceeded",
                    "Complex field nesting exceeds 16 levels",
                    part=self.part,
                    offset=item.start,
                  )
                }
                stack.push({
                  begin: content,
                  separated: false,
                  instruction: "",
                  expression: "",
                  operands: [],
                  dependent: [],
                  results: [],
                  nested_result: false,
                })
              }
              (Some(field), Some("separate")) if !field.separated =>
                field.separated = true
              (Some(field), Some("end")) if field.separated ||
                empty_bidi_outline(field.instruction) => {
                ignore(stack.pop())
                count += 1
                if stack.last() is Some(parent) && !parent.separated {
                  let cached = field.results
                    .map(id => self.nodes[id].text)
                    .join("")
                  guard cached.length() <= 256 - parent.instruction.length() else {
                    @failure.reject(
                      "limit-exceeded",
                      "Nested field instruction is too long",
                      part=self.part,
                      offset=item.start,
                    )
                  }
                  parent.instruction += cached
                  if field.code() is Some(code) && is_page_value_field(code) {
                    let operand = parent.operands.length()
                    parent.operands.push(code)
                    parent.expression += "\u0001" +
                      operand.to_string() +
                      "\u0001"
                    parent.dependent.append(field.dependent)
                    for index, id in field.results {
                      parent.dependent.push(
                        (id, if index == 0 { code } else { "" }),
                      )
                    }
                  } else {
                    parent.expression += cached
                  }
                  for id in field.results {
                    fields[id] = "FIELD-INSTRUCTION-RESULT"
                  }
                } else {
                  if stack.last() is Some(parent) {
                    parent.nested_result = true
                  }
                  if field.code() is Some(code) {
                    keep_running_field(
                      fields,
                      field.results,
                      code,
                      self.nodes,
                      cache,
                    )
                    if code.has_prefix("IF:") &&
                      field.results.get(0) is Some(result) {
                      for (id, child) in field.dependent {
                        dependencies[id] = (result, child)
                      }
                    }
                  } else if strictRefresh && stack.is_empty() && field.separated {
                    self.reject_field_marker(
                      field.begin,
                      "Unsupported standalone field refresh",
                    )
                  }
                }
              }
              (None, Some("end")) if allowOrphanEnd => {
                // ONLYOFFICE ignores an unmatched end in layout. Edit validation stays strict.
                fields[content] = ""
                count += 1
              }
              _ =>
                self.reject_field_marker(
                  content, "Unbalanced complex field marker",
                )
            }
          }
          "instrText" => {
            guard stack.last() is Some(field) && !field.separated else {
              self.reject_field_marker(
                content, "Running instruction outside a field",
              )
            }
            self.check_field_text(content)
            guard item.text.length() <= 256 - field.instruction.length() else {
              @failure.reject(
                "limit-exceeded", "Running field instruction is too long",
              )
            }
            field.instruction += item.text
            field.expression += item.text
          }
          "rPr" => ()
          "t" if stack.last() is Some(field) && field.separated => {
            self.check_field_text(content)
            field.results.push(content)
          }
          _ if !stack.is_empty() =>
            @failure.reject(
              "protected-content", "Extended running field content",
            )
          _ => ()
        }
      }
    } else if !stack.is_empty() {
      @failure.reject(
        "protected-content", "Running field crosses a paragraph boundary",
      )
    }
    guard count <= 64 else {
      @failure.reject(
        "limit-exceeded", "Too many running fields in one paragraph",
      )
    }
  }
  if stack.last() is Some(field) {
    self.reject_field_marker(field.begin, "Incomplete complex field")
  }
  fields
}

///|
fn empty_bidi_outline(instruction : String) -> Bool {
  let tokens = instruction
    .to_upper()
    .replace_all(old="\t", new=" ")
    .split(" ")
    .filter(token => !token.is_empty())
    .map(token => token.to_owned())
    .to_array()
  tokens == ["BIDIOUTLINE"] || tokens == ["BIDIOUTLINE", "\\*", "MERGEFORMAT"]
}
