///|
test "document state preserves immutability, ordering, and dirty counts" {
  let id1 = @base.NodeId::new(1UL)
  let id2 = @base.NodeId::new(2UL)
  let bm = @model.InlineAnchor::new(
    id="bookmark:1",
    kind=@model.Bookmark,
    name=Some("intro"),
    start=0,
    end=5,
  )
  let span = @model.ProtectedSpan::new(
    kind=@model.Citation,
    label="CITATION Doe2020",
    start=6,
    end=17,
  )
  let r0 = @model.RunSlice::new(
    start=0,
    end=6,
    text="Hello ",
    origin=@model.XmlText(xml_node_id=10, has_xml_space_preserve=true),
  )
  let r1 = @model.RunSlice::new(
    start=6,
    end=17,
    text="(Doe, 2020)",
    origin=@model.NonEditable(xml_node_id=14),
  )
  let p1 = @model.Paragraph::new(
    id=id1,
    text="Hello (Doe, 2020)",
    style_id=Some("Normal"),
    runs=ReadOnlyArray::from_array([r0, r1]),
    anchors=ReadOnlyArray::from_array([bm]),
    protected_spans=ReadOnlyArray::from_array([span]),
  )
  let p2 = @model.Paragraph::new(
    id=id2,
    text="Second",
    style_id=Some("Heading1"),
  )
  let img_ref = @base.LogicalResourceRef::new(
    id=@base.ResourceId::new(1UL),
    content_digest="zip-crc32:deadbeef",
    byte_length=128,
    origin=@base.EmbeddedOriginal("word/media/image1.png"),
    export_policy=@base.Allowed,
    reconstructible=false,
  )
  let state0 = @model.DocumentState::new(
    paragraphs=[p1, p2],
    resources=ReadOnlyArray::from_array([img_ref]),
    protection=@model.ProtectionState::none(),
    extensions=@model.ExtensionSummary::new(
      l2_bookmarks=1,
      l3_fields=1,
      l3_citations=1,
    ),
  )
  assert_eq(state0.paragraph_count(), 2)
  assert_eq(state0.has_dirty_paragraphs(), false)
  assert_eq(state0.dirty_paragraph_count(), 0)
  assert_eq(state0.locate_paragraph(id2), Some(1))
  assert_eq(state0.paragraph_ids(), ReadOnlyArray::from_array([id1, id2]))
  assert_eq(state0.resources().length(), 1)
  assert_eq(state0.extensions().l3_citations, 1)
  let updated_p2 = p2.with_edit(
    content_rev=@base.ContentRevision::new(1UL),
    text="Updated",
    runs=ReadOnlyArray::from_array([]),
    anchors=ReadOnlyArray::from_array([]),
    protected_spans=ReadOnlyArray::from_array([]),
    dirty=true,
  )
  let state1 = state0.replace_paragraph(
    updated_p2,
    content_rev=@base.ContentRevision::new(1UL),
  )
  // Original state remains untouched.
  assert_eq(state0.paragraph_by_id(id2).unwrap().text, "Second")
  assert_eq(state0.has_dirty_paragraphs(), false)
  assert_eq(state1.paragraph_by_id(id2).unwrap().text, "Updated")
  assert_eq(state1.has_dirty_paragraphs(), true)
  assert_eq(state1.dirty_paragraph_count(), 1)
}

///|
test "model constructors reject invalid ranges and duplicate ids" {
  let id1 = @base.NodeId::new(1UL)
  let bad_anchor : Result[@model.InlineAnchor, _] = Ok(
    @model.InlineAnchor::new(id="bad", kind=@model.Bookmark, start=5, end=2),
  ) catch {
    e => Err(e)
  }
  assert_true(bad_anchor is Err(@base.InvalidTarget(..)))
  let bad_span : Result[@model.ProtectedSpan, _] = Ok(
    @model.ProtectedSpan::new(kind=@model.Field, label="PAGE", start=-1, end=1),
  ) catch {
    e => Err(e)
  }
  assert_true(bad_span is Err(@base.InvalidTarget(..)))
  let bad_run : Result[@model.RunSlice, _] = Ok(
    @model.RunSlice::new(
      start=0,
      end=3,
      text="hi",
      origin=@model.InsertedAt(offset=0),
    ),
  ) catch {
    e => Err(e)
  }
  assert_true(bad_run is Err(@base.InvalidTarget(..)))
  let p = @model.Paragraph::new(id=id1, text="abc")
  let dup_state : Result[@model.DocumentState, _] = Ok(
    @model.DocumentState::new(paragraphs=[p, p]),
  ) catch {
    e => Err(e)
  }
  assert_true(dup_state is Err(@base.InvalidTarget(..)))
  let oob_anchor = @model.InlineAnchor::new(
    id="oob",
    kind=@model.TextAnchor,
    start=2,
    end=4,
  )
  let bad_p : Result[@model.Paragraph, _] = Ok(
    @model.Paragraph::new(
      id=id1,
      text="abc",
      anchors=ReadOnlyArray::from_array([oob_anchor]),
    ),
  ) catch {
    e => Err(e)
  }
  assert_true(bad_p is Err(@base.InvalidTarget(..)))
  let point = @model.InlineAnchor::new(
    id="pt",
    kind=@model.BookmarkStartOnly,
    start=1,
    end=1,
    start_affinity=@model.After,
    end_affinity=@model.Before,
  )
  assert_eq(point.is_point(), true)
  assert_eq(point.start_affinity, point.end_affinity)
  assert_eq(point.end_xml_node_id, -1)
  assert_eq(point.xml_direct_child, true)
  // dirty_paragraph_ids tracks only dirty paragraphs incrementally.
  let p_a = @model.Paragraph::new(id=@base.NodeId::new(10UL), text="clean-a")
  let p_b = @model.Paragraph::new(id=@base.NodeId::new(20UL), text="clean-b")
  let s0 = @model.DocumentState::new(paragraphs=[p_a, p_b])
  assert_eq(s0.dirty_paragraph_ids(), ReadOnlyArray::from_array([]))
  let s1 = s0.replace_paragraph(
    p_b.with_edit(
      content_rev=@base.ContentRevision::new(1UL),
      text="dirty-b",
      runs=ReadOnlyArray::from_array([]),
      anchors=ReadOnlyArray::from_array([]),
      protected_spans=ReadOnlyArray::from_array([]),
      dirty=true,
    ),
    content_rev=@base.ContentRevision::new(1UL),
  )
  assert_eq(s0.dirty_paragraph_ids(), ReadOnlyArray::from_array([]))
  assert_eq(
    s1.dirty_paragraph_ids(),
    ReadOnlyArray::from_array([@base.NodeId::new(20UL)]),
  )
  let s2 = s1.replace_paragraph(
    s1
    .paragraph_by_id(@base.NodeId::new(20UL))
    .unwrap()
    .with_edit(
      content_rev=@base.ContentRevision::new(2UL),
      text="dirty-b2",
      runs=ReadOnlyArray::from_array([]),
      anchors=ReadOnlyArray::from_array([]),
      protected_spans=ReadOnlyArray::from_array([]),
      dirty=true,
    ),
    content_rev=@base.ContentRevision::new(2UL),
  )
  assert_eq(
    s2.dirty_paragraph_ids(),
    ReadOnlyArray::from_array([@base.NodeId::new(20UL)]),
  )
  let s3 = s2.replace_paragraph(
    s2
    .paragraph_by_id(@base.NodeId::new(20UL))
    .unwrap()
    .with_edit(
      content_rev=@base.ContentRevision::new(3UL),
      text="clean-b-again",
      runs=ReadOnlyArray::from_array([]),
      anchors=ReadOnlyArray::from_array([]),
      protected_spans=ReadOnlyArray::from_array([]),
      dirty=false,
    ),
    content_rev=@base.ContentRevision::new(3UL),
  )
  assert_eq(s3.dirty_paragraph_ids(), ReadOnlyArray::from_array([]))
}
