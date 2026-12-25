///|
fn Session::body_field_source(
  self : Session,
  document : @xml.Document,
  position : Position,
  instruction : String,
  result : String,
) -> @xml.SourceChange raise @failure.Failure {
  let instruction = property_attribute(instruction)
  let result = @xml.escape_text(result)
  self.paragraph_inline_source(document, position, properties => {
    "<od:fldSimple xmlns:od=\"\{word_uri}\" od:instr=\"\{instruction}\" od:dirty=\"true\"><od:r>\{properties}<od:t>\{result}</od:t></od:r></od:fldSimple>"
  })
}

///|
fn Session::paragraph_inline_source(
  self : Session,
  document : @xml.Document,
  position : Position,
  markup : (String) -> String raise @failure.Failure,
) -> @xml.SourceChange raise @failure.Failure {
  let tree = WordTree::new(document)
  let texts = docx_texts(tree).filter(item => {
    item.paragraph == position.paragraph
  })
  let target = for item in texts; offset = 0 {
    let length = inline_text(tree.nodes[item.id]).length()
    if position.offset < offset + length ||
      (position.offset == offset + length && position.affinity == "before") {
      break Some((item.id, position.offset - offset))
    }
    continue offset + length
  } nobreak {
    texts
    .last()
    .map(item => (item.id, inline_text(tree.nodes[item.id]).length()))
  }
  let run = target.bind(pair => {
    let node = tree.nodes[pair.0]
    if node.name == "fldSimple" {
      tree.field_result_run(node.id)
    } else if ["oMath", "oMathPara"].contains(node.name) {
      None
    } else {
      Some(node.parent)
    }
  })
  let properties = if run is Some(run) {
    if self.typing_format is Some(patch) {
      formatted_properties(tree, document, run, "rPr", patch.properties())
    } else {
      tree
      .child(run, "rPr")
      .map(id => tree.standalone_markup(document, id))
      .unwrap_or("")
    }
  } else {
    tree.empty_run_properties(document, position.paragraph)
  }
  let field = markup(properties)
  let paragraph = tree.nodes[position.paragraph]
  let limit = self.opc.budget.entry_limit(history_byte_limit / 2)
  let change : @xml.SourceChange = if target is Some((id, offset)) {
    let node = tree.nodes[id]
    if ["fldSimple", "oMath", "oMathPara"].contains(node.name) {
      {
        node: paragraph.id,
        offset: (if offset == 0 { node.start } else { node.end }) -
        paragraph.start,
        length: 0,
        xml: field,
      }
    } else {
      let parent = tree.nodes[node.parent]
      guard parent.parent == paragraph.id else {
        @failure.reject(
          "protected-content", "Field insertion inside hyperlinks requires editing support",
        )
      }
      let original = tree
        .child(parent.id, "rPr")
        .map(id => tree.standalone_markup(document, id))
        .unwrap_or("")
      let frame = "</\{parent.qualified}>\{field}\{structure_opening(parent)}\{original}"
      if node.name == "t" {
        guard node.attributes.all(a => {
            a.uri == "http://www.w3.org/XML/1998/namespace" && a.name == "space"
          }) &&
          !document.source()[node.start:node.end].contains("<!--") &&
          !document.source()[node.start:node.end].contains("<?") else {
          @failure.reject(
            "protected-content", "Opaque source prevents field insertion",
          )
        }
        {
          node: paragraph.id,
          offset: node.start - paragraph.start,
          length: node.end - node.start,
          xml: inline_markup(node.text[:offset].to_owned(), limit) +
          frame +
          inline_markup(node.text[offset:].to_owned(), limit),
        }
      } else {
        {
          node: paragraph.id,
          offset: (if offset == 0 { node.start } else { node.end }) -
          paragraph.start,
          length: 0,
          xml: frame,
        }
      }
    }
  } else if paragraph.empty {
    {
      node: paragraph.id,
      offset: paragraph.opening_end - paragraph.start - 2,
      length: 2,
      xml: ">\{field}</\{paragraph.qualified}>",
    }
  } else {
    {
      node: paragraph.id,
      offset: paragraph.closing_start - paragraph.start,
      length: 0,
      xml: field,
    }
  }
  guard change.xml.length() <= limit else {
    @failure.reject("limit-exceeded", "Field insertion source exceeds budget")
  }
  change
}

///|
fn Session::prepare_body_page_field(
  self : Session,
  field : String,
  probe~ : @layout.TextProbe,
  profile~ : Map[String, String],
  images~ : @layout.Images,
  parts~ : Map[String, @xml.Document] = self.parts,
  part_edits~ : Map[String, Array[@xml.Edit]] = Map([]),
  created~ : Map[String, @xml.Document] = Map([]),
) -> (Edit, @xml.Document) raise @failure.Failure {
  let working = { ..self, parts, }
  let instruction = running_field_instruction(field)
  let result = if field.has_prefix("CITATION:") {
    working.citation_text(field[9:].to_owned())
  } else {
    "1"
  }
  guard self.selection is Some(selection) else {
    @failure.reject("invalid-position", "Select a document position first")
  }
  let original = self.document()
  WordTree::new(original).check_body_field_target(field)
  ignore(working.editable_page_section(WordTree::new(original)))
  let prepared = working.prepare_plain_range(selection, "")
  let document = prepared.map(p => p.document).unwrap_or(original)
  let position = prepared
    .bind(p => p.edit.after)
    .map(s => s.focus)
    .unwrap_or(selection.focus)
  let steps = prepared.map(p => p.edit.xml.copy()).unwrap_or([])
  let change = working.body_field_source(
    document, position, instruction, result,
  )
  let (candidate, edit) = document.edit_source([change])
  steps.push(edit)
  let before = WordTree::new(document)
  let tree = WordTree::new(candidate)
  let inserted = tree.children[position.paragraph]
    .iter()
    .find_first(id => {
      tree.nodes[id].name == "fldSimple" && !before.nodes.contains(id)
    })
    .unwrap()
  let flow = { ..working, document: Some(candidate), }.flow()
  let layout = @layout.paginate(probe, flow, profile, images)
  guard layout.diagnostics.is_empty() else {
    @failure.reject(
      "unsupported-layout", "Field insertion requires a complete layout",
    )
  }
  let (candidate, edit) = candidate.edit_text(
    working.field_cache_changes(tree, [inserted], layout),
  )
  steps.push(edit)
  let mut bytes = xml_part_edit_bytes(part_edits, created)
  guard bytes <= history_byte_limit else {
    @failure.reject("limit-exceeded", "Field insertion history exceeds budget")
  }
  for step in steps {
    let size = edit_bytes(step)
    guard size <= history_byte_limit - bytes else {
      @failure.reject(
        "limit-exceeded", "Field insertion history exceeds budget",
      )
    }
    bytes += size
  }
  let focus = {
    ..position,
    offset: position.offset + 1,
    affinity: "after",
    bidiLevel: None,
    frameStart: None,
  }
  working.check_position_in(candidate, focus)
  let paragraphs = prepared
    .map(p => p.edit.paragraphs)
    .unwrap_or([position.paragraph])
  (
    {
      xml: steps,
      parts: part_edits,
      created,
      created_media: Map([]),
      before: self.selection,
      after: Some({ anchor: focus, focus, }),
      paragraphs,
      bytes,
    },
    candidate,
  )
}

///|
/// Replaces the current range with one page field, caching its actual layout value.
pub fn Session::insert_body_page_field(
  self : Session,
  revision : Int32,
  field : String,
  probe~ : @layout.TextProbe,
  profile~ : Map[String, String],
  images~ : @layout.Images,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  let (edit, candidate) = self.prepare_body_page_field(
    field,
    probe~,
    profile~,
    images~,
  )
  self.commit_edit(edit, candidate)
  self.edit_result(edit.paragraphs)
}
