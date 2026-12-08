///|
test "Deferred XML keeps source, node identity and history exact" {
  let original = @xml.Document::parse(
    b"<r><a><c>one</c><c>two</c></a><b><c>three</c></b></r>", "sheet.xml", 8, 1024,
  )
  let old = original.nodes()[2]
  let parent = original.nodes()[1]
  let (first, first_edit) = original.edit_source(
    [
      {
        node: parent.id,
        offset: old.start - parent.start,
        length: old.end - old.start,
        xml: "<c>上😀</c>",
      },
    ],
    defer_source=true,
  )
  let same_width : @xml.SourceChange = {
    node: parent.id,
    offset: old.start - parent.start,
    length: old.end - old.start,
    xml: "<c>123</c>",
  }
  let (fast, history) = original.edit_source([same_width], defer_source=true)
  assert_eq(fast.stable_subtree_range(original), None)
  assert_eq(
    fast.source(),
    "<r><a><c>123</c><c>two</c></a><b><c>three</c></b></r>",
  )
  let restored = fast.apply(history, forward=false)
  let replayed = restored.apply(history, forward=true)
  assert_eq(
    replayed.nodes().map(node => node.id),
    fast.nodes().map(node => node.id),
  )
  assert_eq(replayed.bytes(), fast.bytes())
  let other = first.children(0)[1]
  let child = first.children(other.id)[0]
  let (next, next_edit) = first.edit_source(
    [
      {
        node: other.id,
        offset: child.start - other.start,
        length: child.end - child.start,
        xml: "<c>再改</c>",
      },
    ],
    defer_source=true,
  )
  let expected = "<r><a><c>上😀</c><c>two</c></a><b><c>再改</c></b></r>"
  assert_eq(next.source_view(0, 19), expected[:19])
  assert_eq(next.source(), expected)
  assert_eq(next.serialized_size(), next.bytes().length().to_int64())
  let undone = next.apply(next_edit, forward=false)
  assert_eq(undone.source(), first.source())
  let restored = undone.apply(first_edit, forward=false)
  assert_true(restored.is_original())
  assert_eq(restored.nodes()[2].id, old.id)
  let replayed = restored
    .apply(first_edit, forward=true)
    .apply(next_edit, forward=true)
  assert_eq(replayed.bytes(), next.bytes())
  assert_eq(
    replayed.nodes().map(node => node.id),
    next.nodes().map(node => node.id),
  )
  let rewritten = first.edit_source([
      {
        node: other.id,
        offset: other.opening_end - other.start - 1,
        length: 0,
        xml: " s=\"2\"",
      },
    ]).0
  assert_eq(rewritten.children(0)[1].attribute("s"), Some("2"))

  let root = first.nodes()[0]
  let edit_target = first.children(other.id)[0]
  let (resized, edit) = first.edit_source(
    [
      {
        node: edit_target.id,
        offset: edit_target.opening_end - edit_target.start,
        length: 5,
        xml: "longer 文本",
      },
    ],
    defer_source=true,
  )
  assert_eq(
    resized.source(),
    "<r><a><c>上😀</c><c>two</c></a><b><c>longer 文本</c></b></r>",
  )
  assert_eq(resized.nodes()[0].end, root.end + 4)
  assert_eq(
    resized.nodes().map(node => node.id),
    first.nodes().map(node => node.id),
  )
  assert_eq(resized.find_node(first.nodes()[2].id).unwrap().text, "上😀")
  assert_eq(resized.apply(edit, forward=false).bytes(), first.bytes())
}

///|
test "Deferred text edits preserve escaped XML and following source ranges" {
  let original = @xml.Document::parse(
    b"<r><t>One</t><t xml:space=\"preserve\">Two</t></r>", "part.xml", 8, 1024,
  )
  let first = original.nodes()[1].id
  let second = original.nodes()[2].id
  let (edited, undo) = original.edit_text(
    Map([(first, " <&\r中😀 ")]),
    defer_source=true,
  )
  let node = edited.node(first)
  assert_eq(edited.stable_subtree_range(original), Some((1, 2)))
  assert_eq(node.text, " <&\r中😀 ")
  assert_eq(
    edited.source_view(node.start, node.end),
    "<t xml:space=\"preserve\"> &lt;&amp;&#13;中😀 </t>",
  )
  let following = edited.node(second)
  assert_eq(
    edited.source_view(following.start, following.end),
    "<t xml:space=\"preserve\">Two</t>",
  )
  let (twice, step) = edited.edit_text(
    Map([(second, "Three")]),
    defer_source=true,
  )
  assert_eq(twice.stable_subtree_range(edited), Some((2, 3)))
  assert_eq(twice.stable_subtree_range(original), None)
  assert_eq(
    twice.source(),
    "<r><t xml:space=\"preserve\"> &lt;&amp;&#13;中😀 </t><t xml:space=\"preserve\">Three</t></r>",
  )
  let once = twice.apply(step, forward=false)
  assert_eq(once.stable_subtree_range(twice), Some((2, 3)))
  let restored = once.apply(undo, forward=false)
  assert_eq(restored.bytes(), original.bytes())
  let replayed = restored.apply(undo, forward=true).apply(step, forward=true)
  assert_eq(replayed.bytes(), twice.bytes())
}
