///|
priv enum ParsedFlowBlock {
  Paragraph(@layout.Paragraph)
  Table(@layout.Table)
  Contents(Array[@layout.Paragraph])
}

///|
priv struct FlowBlockEntry {
  start : Int32
  end : Int32
  ids : Array[Int32]
  parsed : ParsedFlowBlock
  diagnostics : Array[String]
  properties : Array[String]
  mut numbering : (Int32, Int32)??
  mut automatic_spacing : (Bool, Bool)?
  mut contextual_spacing : Bool?
  mut outline_level : Result[Int32?, String]?
  reused : Bool
}

///|
priv struct FlowBlocks {
  source : WordSource
  order : Array[Int32]
  namespaces : (
    ReadOnlyArray[(String, String)],
    ReadOnlyArray[(String, String)],
  )
  parts : Map[String, @xml.Document]
  media : Map[String, Bytes]
  background : String
  style_reason : String
  note_refs : Map[Int32, (String, String)]
  field_spans : Set[Int32]
  review_mode : String
  entries : Map[Int32, FlowBlockEntry]
}

///|
priv struct FlowBlockReuse {
  previous : FlowBlocks?
  next : Map[Int32, FlowBlockEntry]
  enabled : Bool
}

///|
fn flow_block_namespaces(
  tree : WordTree,
  body : Int32,
) -> (ReadOnlyArray[(String, String)], ReadOnlyArray[(String, String)]) {
  (tree.nodes[0].namespaces, tree.nodes[body].namespaces)
}

///|
fn Session::flow_block_reuse(
  self : Session,
  tree : WordTree,
  body : Int32,
  background : String,
  style_reason : String,
  note_refs : Map[Int32, (String, String)],
  blocks : Ref[FlowBlocks?]?,
) -> FlowBlockReuse {
  let enabled = blocks is Some(_) &&
    tree.index_markers.is_empty() &&
    tree.review_ends.is_empty()
  let previous = if enabled && blocks is Some(blocks) {
    blocks.val.filter(cache => {
      cache.namespaces == flow_block_namespaces(tree, body) &&
      physical_equal(cache.parts, self.parts) &&
      physical_equal(cache.media, self.media) &&
      cache.background == background &&
      cache.style_reason == style_reason &&
      cache.note_refs == note_refs &&
      cache.review_mode == self.review_mode &&
      cache.field_spans.length() == tree.field_spans.length() &&
      cache.field_spans.iter().all(id => tree.field_spans.contains(id))
    })
  } else {
    None
  }
  {
    previous,
    next: Map(
      [],
      capacity=if enabled { tree.children[body].length() } else { 0 },
    ),
    enabled,
  }
}

///|
fn merge_flow_diagnostics(
  output : Array[String],
  messages : Array[String],
) -> Unit {
  for message in messages {
    if !output.contains(message) {
      output.push(message)
    }
  }
}

///|
fn Session::append_flow_block(
  self : Session,
  tree : WordTree,
  styles : Styles,
  id : Int32,
  paragraphs : Array[@layout.Paragraph],
  tables : Array[@layout.Table],
  diagnostics : Array[String],
  background : String,
  note_refs : Map[Int32, (String, String)],
  reuse : FlowBlockReuse,
  toc~ : TableOfContents? = None,
) -> Unit raise @failure.Failure {
  let node = tree.nodes[id]
  fn parse(output : Array[String]) -> ParsedFlowBlock raise @failure.Failure {
    if toc is Some(toc) {
      let content = tree.nodes[toc.paragraphs[0]].parent
      Contents(
        tree.children[content].map(paragraph => {
          let p = self.paragraph(
            tree,
            styles,
            paragraph,
            output,
            background~,
            note_refs~,
          )
          { ..p, readOnlyReason: toc.edit_reason(), }
        }),
      )
    } else if node.name == "p" {
      Paragraph(
        self.paragraph(tree, styles, id, output, background~, note_refs~),
      )
    } else {
      Table(
        self.table(
          tree,
          styles,
          id,
          paragraphs.length(),
          output,
          background~,
          note_refs~,
        ),
      )
    }
  }
  // Only an entire content control has a local layout range when a field spans paragraphs.
  let parsed = if !reuse.enabled ||
    (toc is None && !tree.field_spans.is_empty()) {
    parse(diagnostics)
  } else {
    let prior = reuse.previous.bind(previous => {
      previous.entries
      .get(id)
      .filter(entry => {
        previous.source[entry.start:entry.end] ==
        tree.source[node.start:node.end] &&
        !entry.parsed.contains_linked_text_box()
      })
    })
    let ids = if reuse.previous is Some(previous) &&
      prior is Some(entry) &&
      physical_equal(previous.order, tree.order) {
      entry.ids
    } else {
      tree.descendants(id)
    }
    let entry = match prior {
      Some(entry) if entry.reused &&
        entry.start == node.start &&
        entry.end == node.end &&
        physical_equal(entry.ids, ids) => entry
      Some(entry) if entry.ids == ids =>
        { ..entry, start: node.start, end: node.end, reused: true, }
      _ => {
        let messages = []
        let parsed = parse(messages)
        {
          start: node.start,
          end: node.end,
          ids,
          parsed,
          diagnostics: messages,
          properties: [],
          numbering: None,
          automatic_spacing: None,
          contextual_spacing: None,
          outline_level: None,
          reused: false,
        }
      }
    }
    merge_flow_diagnostics(diagnostics, entry.diagnostics)
    reuse.next[id] = entry
    entry.parsed
  }
  match parsed {
    Paragraph(paragraph) => paragraphs.push(paragraph)
    Contents(items) => paragraphs.append(items)
    Table(table) =>
      tables.push(
        if table.beforeParagraph == paragraphs.length() {
          table
        } else {
          { ..table, beforeParagraph: paragraphs.length(), }
        },
      )
  }
}

///|
fn ParsedFlowBlock::contains_linked_text_box(self : ParsedFlowBlock) -> Bool {
  match self {
    Paragraph(paragraph) =>
      paragraph.spans.any(span => {
        match span.drawing {
          Some({ content: @layout.TextBox(_, text), .. }) => text.linked()
          _ => false
        }
      })
    _ => false
  }
}

///|
fn WordTree::flow_property_diagnostics(
  self : WordTree,
  part : String,
  output : Array[String],
  blocks : Map[Int32, FlowBlockEntry],
) -> Unit {
  let mut block : FlowBlockEntry? = None
  let mut index = 0
  while index < self.order.length() {
    let id = self.order[index]
    index += 1
    let node = self.nodes[id]
    if node.uri != word_uri {
      continue
    }
    if block is Some(entry) && node.start >= entry.end {
      if !entry.reused {
        merge_flow_diagnostics(output, entry.properties)
      }
      block = None
    }
    if blocks.get(id) is Some(entry) {
      if entry.reused {
        merge_flow_diagnostics(output, entry.properties)
        index += entry.ids.length() - 1
        block = None
        continue
      }
      block = Some(entry)
    }
    match block {
      Some(entry) =>
        if !entry.reused {
          self.diagnose_properties(id, part, entry.properties)
        }
      None => self.diagnose_properties(id, part, output)
    }
  }
  if block is Some(entry) && !entry.reused {
    merge_flow_diagnostics(output, entry.properties)
  }
}
