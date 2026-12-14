///|
fn Session::check_drawing_text(
  self : Session,
  tree : WordTree,
  id : Int32,
  remove~ : Bool = false,
) -> Unit raise @failure.Failure {
  if tree.drawing_data(id).1.attribute("uri") == Some(word_shape_uri) {
    ignore(self.editable_shape(tree, id, text_edit=!remove))
    if remove {
      guard !tree.shape_locked(id, "noDelete") else {
        @failure.reject("protected-content", "Shape deletion is locked")
      }
      tree.check_picture_references(id)
    }
  } else if tree.drawing_data(id).1.attribute("uri") == Some(chart_uri) {
    ignore(
      self.editable_chart(
        tree,
        id,
        operation=if remove { ChartDelete } else { ChartRetain },
      ),
    )
    if remove {
      tree.check_picture_references(id)
    }
  } else {
    ignore(self.editable_picture(tree, id, replace=!remove, remove~))
  }
}

///|
fn Session::check_native_drawings(
  self : Session,
  tree : WordTree,
  paragraph : Int32,
) -> Unit raise @failure.Failure {
  self.check_text_box_paragraph(tree, paragraph)
  for id in tree.descendants(paragraph) {
    if tree.nodes[id].uri == word_uri &&
      ["object", "pict"].contains(tree.nodes[id].name) {
      @failure.reject(
        "protected-content",
        if tree.nodes[id].name == "object" {
          "Embedded object previews are read-only"
        } else {
          "Legacy drawings are read-only"
        },
      )
    }
    if tree.nodes[id].uri == word_uri && tree.nodes[id].name == "drawing" {
      self.check_drawing_text(tree, id)
    } else if tree.math_root(id) {
      ignore(self.math_target(tree, id))
    }
  }
}

///|
fn WordTree::has_drawing_range(
  self : WordTree,
  texts : Array[TextNode],
  start : Int32,
  end : Int32,
  fields~ : Bool = false,
) -> Bool {
  for item in texts; cursor = 0 {
    let length = inline_text(self.nodes[item.id]).length()
    if (
        self.nodes[item.id].name == "drawing" ||
        (
          fields &&
          (
            ["fldSimple", "oMath", "oMathPara"].contains(
              self.nodes[item.id].name,
            ) ||
            note_reference(self.nodes[item.id])
          )
        )
      ) &&
      start < cursor + length &&
      end > cursor {
      return true
    }
    continue cursor + length
  }
  false
}

///|
fn Session::check_drawing_range(
  self : Session,
  tree : WordTree,
  range : ParagraphRange,
) -> Unit raise @failure.Failure {
  let texts = docx_texts(tree)
  for paragraph in range.paragraphs {
    let start = if paragraph == range.start.paragraph {
      range.start.offset
    } else {
      0
    }
    let end = if paragraph == range.end.paragraph {
      range.end.offset
    } else {
      0x7fffffff
    }
    for item in texts.filter(item => item.paragraph == paragraph); cursor = 0 {
      let length = inline_text(tree.nodes[item.id]).length()
      if tree.nodes[item.id].name == "drawing" &&
        start < cursor + length &&
        end > cursor {
        self.check_drawing_text(tree, item.id, remove=true)
      }
      continue cursor + length
    }
  }
}

///|
fn Session::drawing_text_changes(
  self : Session,
  tree : WordTree,
  id : Int32,
  text : String,
  image_offset : Int32?,
  limit : Int32,
) -> Array[@xml.SourceChange] raise @failure.Failure {
  let node = tree.nodes[id]
  // Splitting a paragraph moves runs; anchor changes to its unchanged container.
  let paragraph = tree.nodes[tree.nodes[node.parent].parent]
  let parent = tree.nodes[paragraph.parent]
  let changes : Array[@xml.SourceChange] = []
  if image_offset is Some(offset) {
    self.check_drawing_text(tree, id)
    guard offset >= 0 && offset < text.length() && text[offset] == '\ufffc' else {
      abort("Invalid retained image position")
    }
    for
      (position, value) in [
        (node.start, text[:offset].to_owned()),
        (node.end, text[offset + 1:].to_owned()),
      ] {
      if !value.is_empty() {
        changes.push({
          node: parent.id,
          offset: position - parent.start,
          length: 0,
          xml: inline_markup(value, limit),
        })
      }
    }
  } else {
    self.check_drawing_text(tree, id, remove=true)
    changes.push({
      node: parent.id,
      offset: node.start - parent.start,
      length: node.end - node.start,
      xml: if text.is_empty() {
        ""
      } else {
        inline_markup(text, limit)
      },
    })
  }
  changes
}

///|
fn WordTree::split_drawing_input(
  self : WordTree,
  document : @xml.Document,
  paragraph : Int32,
  insertion : Int32,
  offset : Int32,
  parts : Array[String],
  tail : String,
  limit : Int32,
) -> Array[@xml.SourceChange] raise @failure.Failure {
  let node = self.nodes[insertion]
  let run = self.nodes[node.parent]
  let p = self.nodes[paragraph]
  let parent = self.nodes[p.parent]
  let properties = self
    .child(run.id, "rPr")
    .map(id => {
      let value = self.nodes[id]
      document.source()[value.start:value.end].to_owned()
    })
    .unwrap_or("")
  let frame = "</\{run.qualified}></\{p.qualified}>" +
    structure_opening(p) +
    self.continuation_properties(document, paragraph) +
    structure_opening(run) +
    properties
  let output = StringBuilder()
  let mut units = 0
  for i, part in parts {
    if i > 0 {
      units += frame.length()
      output.write_string(frame)
    }
    guard units <= limit else {
      @failure.reject(
        "limit-exceeded", "Picture paragraph split exceeds source budget",
      )
    }
    let markup = inline_markup(part, limit - units)
    units += markup.length()
    guard units <= limit else {
      @failure.reject(
        "limit-exceeded", "Picture paragraph split exceeds source budget",
      )
    }
    output.write_string(markup)
  }
  let retained = offset == 1 || tail == "\ufffc"
  let position = if offset == 1 { node.end } else { node.start }
  [
    {
      node: parent.id,
      offset: position - parent.start,
      length: if retained {
        0
      } else {
        node.end - node.start
      },
      xml: output.to_string(),
    },
  ]
}
