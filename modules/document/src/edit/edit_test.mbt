///|
test "replace_text relocates anchors and protected spans, undo and redo restore exact state" {
  let bm = @model.InlineAnchor::new(
    id="bm:1",
    kind=@model.Bookmark,
    name=Some("tail"),
    start=18,
    end=21,
  )
  let cite = @model.ProtectedSpan::new(
    kind=@model.Citation,
    label="CITATION Doe2020",
    start=6,
    end=17,
  )
  let r0 = @model.RunSlice::new(
    start=0,
    end=6,
    text="Intro ",
    origin=@model.XmlText(xml_node_id=10, has_xml_space_preserve=true),
  )
  let r1 = @model.RunSlice::new(
    start=6,
    end=17,
    text="(Doe, 2020)",
    origin=@model.NonEditable(xml_node_id=14),
  )
  let r2 = @model.RunSlice::new(
    start=17,
    end=21,
    text=" end",
    origin=@model.XmlText(xml_node_id=18, has_xml_space_preserve=true),
  )
  let p0 = @model.Paragraph::new(
    id=@base.NodeId::new(1UL),
    xml_node_id=5,
    text="Intro (Doe, 2020) end",
    runs=ReadOnlyArray::from_array([r0, r1, r2]),
    anchors=ReadOnlyArray::from_array([bm]),
    protected_spans=ReadOnlyArray::from_array([cite]),
  )
  let session = @edit.DocumentSession::new(
    doc_id=@base.DocumentId::new(1UL),
    origin_digest="test-origin",
    paragraphs=[p0],
  )
  let pid = session.state().paragraph_ids()[0]
  let after = @edit.replace_text(session, pid, 0, 5, "Prelude")
  let p_after = after.paragraph_by_id(pid).unwrap()
  assert_eq(p_after.text, "Prelude (Doe, 2020) end")
  assert_eq(p_after.dirty, true)
  assert_eq(p_after.protected_spans[0].start, 8)
  assert_eq(p_after.protected_spans[0].end, 19)
  assert_eq(p_after.anchors[0].start, 20)
  assert_eq(p_after.anchors[0].end, 23)
  assert_eq(p_after.runs[0].text, "Prelude ")
  assert_eq(p_after.runs[0].modified, true)
  assert_eq(p_after.runs[1].modified, false)
  assert_eq(p_after.runs[2].start, 19)
  assert_eq(p_after.runs[2].end, 23)
  // Undo restores exact text, offsets, and clean dirty flag.
  let undone = @edit.undo(session).unwrap()
  let p_undone = undone.paragraph_by_id(pid).unwrap()
  assert_eq(p_undone.text, "Intro (Doe, 2020) end")
  assert_eq(p_undone.dirty, false)
  assert_eq(p_undone.protected_spans[0].start, 6)
  assert_eq(p_undone.anchors[0].start, 18)
  assert_eq(undone.has_dirty_paragraphs(), false)
  // Redo reapplies exact edit.
  let redone = @edit.redo(session).unwrap()
  assert_eq(
    redone.paragraph_by_id(pid).unwrap().text,
    "Prelude (Doe, 2020) end",
  )
  assert_eq(redone.has_dirty_paragraphs(), true)
}

///|
test "overlapping protected span and non-migratable anchor reject with zero mutation" {
  let fixed_anchor = @model.InlineAnchor::new(
    id="locked",
    kind=@model.TextAnchor,
    start=8,
    end=12,
    migratable=false,
  )
  let cite = @model.ProtectedSpan::new(
    kind=@model.Citation,
    label="CITATION X",
    start=2,
    end=6,
  )
  let p0 = @model.Paragraph::new(
    id=@base.NodeId::new(1UL),
    text="A (X1) B tail",
    anchors=ReadOnlyArray::from_array([fixed_anchor]),
    protected_spans=ReadOnlyArray::from_array([cite]),
  )
  let session = @edit.DocumentSession::new(
    doc_id=@base.DocumentId::new(2UL),
    origin_digest="test-origin",
    paragraphs=[p0],
  )
  let pid = session.state().paragraph_ids()[0]
  // Overlapping protected citation span is rejected.
  let r1 : Result[@model.DocumentState, _] = Ok(
    @edit.replace_text(session, pid, 3, 5, "Y"),
  ) catch {
    e => Err(e)
  }
  assert_true(r1 is Err(@base.UnsupportedConstruct(..)))
  // Inserting strictly inside protected span is rejected.
  let r2 : Result[@model.DocumentState, _] = Ok(
    @edit.replace_text(session, pid, 4, 4, "Z"),
  ) catch {
    e => Err(e)
  }
  assert_true(r2 is Err(@base.UnsupportedConstruct(..)))
  // Shifting a non-migratable anchor before it is rejected.
  let r3 : Result[@model.DocumentState, _] = Ok(
    @edit.replace_text(session, pid, 0, 1, "AAA"),
  ) catch {
    e => Err(e)
  }
  assert_true(r3 is Err(@base.UnsupportedConstruct(..)))
  // Overlapping non-migratable anchor is rejected.
  let r4 : Result[@model.DocumentState, _] = Ok(
    @edit.replace_text(session, pid, 9, 11, "ZZ"),
  ) catch {
    e => Err(e)
  }
  assert_true(r4 is Err(@base.UnsupportedConstruct(..)))
  // Zero mutation confirmed.
  assert_eq(session.state().paragraph_by_id(pid).unwrap().text, "A (X1) B tail")
  assert_eq(session.can_undo(), false)
  // Editing strictly AFTER the non-migratable anchor succeeds.
  let ok = @edit.replace_text(session, pid, 12, 13, "!!")
  assert_eq(ok.paragraph_by_id(pid).unwrap().text, "A (X1) B tai!!")
  assert_eq(ok.paragraph_by_id(pid).unwrap().anchors[0].start, 8)
}

///|
test "L4 protection, surrogate boundaries, invalid XML chars, permissions, and cancel" {
  let prot = @model.ProtectionState::new(
    document_protected=true,
    reason=Some("readOnly enforced"),
  )
  let prot_session = @edit.DocumentSession::from_texts(
    doc_id=@base.DocumentId::new(3UL),
    origin_digest="prot",
    texts=["Hello"],
    protection=prot,
  )
  let prot_pid = prot_session.state().paragraph_ids()[0]
  let p_res : Result[@model.DocumentState, _] = Ok(
    @edit.replace_paragraph_text(prot_session, prot_pid, "Nope"),
  ) catch {
    e => Err(e)
  }
  assert_true(p_res is Err(@base.PermissionDenied(..)))
  assert_eq(
    prot_session.state().paragraph_by_id(prot_pid).unwrap().text,
    "Hello",
  )
  let session = @edit.DocumentSession::from_texts(
    doc_id=@base.DocumentId::new(4UL),
    origin_digest="emoji",
    texts=["a😀b"],
  )
  let pid = session.state().paragraph_ids()[0]
  // Index 2 sits inside the UTF-16 surrogate pair for 😀 (length 2).
  let s_res : Result[@model.DocumentState, _] = Ok(
    @edit.replace_text(session, pid, 1, 2, "x"),
  ) catch {
    e => Err(e)
  }
  assert_true(s_res is Err(@base.InvalidTarget(..)))
  // Invalid XML 1.0 control char (NUL) is rejected.
  let x_res : Result[@model.DocumentState, _] = Ok(
    @edit.replace_text(session, pid, 0, 1, "A\u0000B"),
  ) catch {
    e => Err(e)
  }
  assert_true(x_res is Err(@base.InvalidTarget(..)))
  // Read-only permission set is rejected.
  let perm_res : Result[@model.DocumentState, _] = Ok(
    @edit.replace_text(
      session,
      pid,
      0,
      1,
      "Z",
      permissions=@base.PermissionSet::read_only(),
    ),
  ) catch {
    e => Err(e)
  }
  assert_true(perm_res is Err(@base.PermissionDenied(..)))
  // Cancelled token is rejected.
  let cancel = @base.CancellationToken::new()
  cancel.cancel(reason="abort")
  let c_res : Result[@model.DocumentState, _] = Ok(
    @edit.replace_text(session, pid, 0, 1, "Z", cancel~),
  ) catch {
    e => Err(e)
  }
  assert_true(c_res is Err(@base.Cancelled(..)))
  assert_eq(session.state().paragraph_by_id(pid).unwrap().text, "a😀b")
  assert_eq(session.can_undo(), false)
  // Whole surrogate replacement works cleanly.
  let ok = @edit.replace_text(session, pid, 1, 3, "🎉")
  assert_eq(ok.paragraph_by_id(pid).unwrap().text, "a🎉b")
  // attach_anchor rejects anchors splitting a UTF-16 surrogate pair (zero mutation).
  let bad_start_anchor = @model.InlineAnchor::new(
    id="bad-start",
    kind=@model.TextAnchor,
    start=2,
    end=3,
  )
  let bad_start_res : Result[@model.DocumentState, _] = Ok(
    @edit.attach_anchor(session, pid, bad_start_anchor),
  ) catch {
    e => Err(e)
  }
  assert_true(bad_start_res is Err(@base.InvalidTarget(..)))
  let bad_end_anchor = @model.InlineAnchor::new(
    id="bad-end",
    kind=@model.TextAnchor,
    start=0,
    end=2,
  )
  let bad_end_res : Result[@model.DocumentState, _] = Ok(
    @edit.attach_anchor(session, pid, bad_end_anchor),
  ) catch {
    e => Err(e)
  }
  assert_true(bad_end_res is Err(@base.InvalidTarget(..)))
  assert_eq(session.state().paragraph_by_id(pid).unwrap().anchors.length(), 0)
  // attach_anchor accepts valid surrogate boundaries without bumping ContentRevision.
  let rev_before_attach = session.snapshot().content_revision()
  let id_before_attach = session.snapshot().state_identity()
  let good_anchor = @model.InlineAnchor::new(
    id="good-emoji",
    kind=@model.TextAnchor,
    start=1,
    end=3,
  )
  let attached = @edit.attach_anchor(session, pid, good_anchor)
  assert_eq(attached.paragraph_by_id(pid).unwrap().anchors.length(), 1)
  assert_eq(session.snapshot().content_revision(), rev_before_attach)
  assert_true(session.snapshot().state_identity() != id_before_attach)
  // Undo removes attached anchor and redo restores it.
  let undone_attach = @edit.undo(session).unwrap()
  assert_eq(undone_attach.paragraph_by_id(pid).unwrap().anchors.length(), 0)
  let redone_attach = @edit.redo(session).unwrap()
  assert_eq(redone_attach.paragraph_by_id(pid).unwrap().anchors.length(), 1)
}

///|
test "DomainSession enforces UTF-16 max_bytes budget and chains StateIdentity deterministically" {
  let session = @edit.DocumentSession::from_texts(
    doc_id=@base.DocumentId::new(10UL),
    origin_digest="budget-origin",
    texts=["hello"],
  )
  let pid = session.state().paragraph_ids()[0]
  let snap0 = session.snapshot()
  let tight_budget = @base.Budget::new(
    max_ops=10,
    max_nodes=10,
    max_bytes=4,
    max_resources=10,
  )
  // "abc" = 6 UTF-16 bytes > max_bytes=4 -> rejected with zero mutation.
  let over : Result[@model.DocumentState, _] = Ok(
    @edit.replace_text(session, pid, 0, 1, "abc", budget=tight_budget),
  ) catch {
    e => Err(e)
  }
  assert_true(
    over is Err(@base.BudgetExceeded(kind="bytes", actual=6, limit=4)),
  )
  assert_eq(session.state().paragraph_by_id(pid).unwrap().text, "hello")
  assert_eq(session.snapshot().state_identity(), snap0.state_identity())
  assert_eq(session.can_undo(), false)
  // "ab" = 4 UTF-16 bytes <= max_bytes=4 -> succeeds and advances StateIdentity.
  let ok = @edit.replace_text(session, pid, 0, 1, "ab", budget=tight_budget)
  assert_eq(ok.paragraph_by_id(pid).unwrap().text, "abello")
  let snap1 = session.snapshot()
  assert_true(snap1.state_identity() != snap0.state_identity())
  // Undo restores exact prior StateIdentity and ContentRevision.
  ignore(@edit.undo(session))
  let snap_undone = session.snapshot()
  assert_eq(snap_undone.state_identity(), snap0.state_identity())
  assert_eq(snap_undone.content_revision(), snap0.content_revision())
  assert_true(snap_undone.version_id() != snap0.version_id())
}

///|
test "R4 P0-01 line ending normalization and XML 1.0 validation at edit boundary" {
  let bm = @model.InlineAnchor::new(
    id="bm:after",
    kind=@model.Bookmark,
    name=Some("after"),
    start=2,
    end=3,
  )
  let p0 = @model.Paragraph::new(
    id=@base.NodeId::new(1UL),
    text="abc",
    anchors=ReadOnlyArray::from_array([bm]),
  )
  let session = @edit.DocumentSession::new(
    doc_id=@base.DocumentId::new(20UL),
    origin_digest="r4-eol",
    paragraphs=[p0],
  )
  let pid = session.state().paragraph_ids()[0]
  // CRLF normalizes to single LF before offsets, anchors, and bytes_delta.
  let tight = @base.Budget::new(
    max_ops=10,
    max_nodes=10,
    max_bytes=6,
    max_resources=10,
  )
  // "X\r\nY" normalizes to "X\nY" (3 UTF-16 code units = 6 bytes, fits max_bytes=6).
  let after = @edit.replace_text(session, pid, 1, 2, "X\r\nY", budget=tight)
  let p_after = after.paragraph_by_id(pid).unwrap()
  assert_eq(p_after.text, "aX\nYc")
  assert_eq(p_after.anchors[0].start, 4)
  assert_eq(p_after.anchors[0].end, 5)
  // Replacing "\n" with "\r\n" is a semantic no-op (does not bump revision or undo stack).
  let rev_before = session.snapshot().content_revision()
  ignore(@edit.replace_text(session, pid, 2, 3, "\r\n"))
  assert_eq(session.snapshot().content_revision(), rev_before)
  // Standalone CR and mixed CR/CRLF normalize to canonical LF while preserving tab.
  let mixed = @edit.replace_text(session, pid, 2, 3, "\r\t\r\n\r")
  assert_eq(mixed.paragraph_by_id(pid).unwrap().text, "aX\n\t\n\nYc")
  // Disallowed XML 1.0 chars and lone surrogates are rejected pre-commit with zero mutation.
  let rev_mid = session.snapshot().content_revision()
  let lone_hi = String::from_array([Int32::unsafe_to_char(0xd800)])
  let bad_inputs = ["\u{0000}", "\u{0007}", "\r\u{0007}", "\u{FFFE}", lone_hi]
  for bad in bad_inputs {
    let res : Result[@model.DocumentState, _] = Ok(
      @edit.replace_text(session, pid, 0, 1, bad),
    ) catch {
      e => Err(e)
    }
    assert_true(res is Err(@base.InvalidTarget(..)))
  }
  assert_eq(session.snapshot().content_revision(), rev_mid)
  assert_eq(session.state().paragraph_by_id(pid).unwrap().text, "aX\n\t\n\nYc")
  // Undo twice returns cleanly to initial "abc".
  ignore(@edit.undo(session))
  let undone = @edit.undo(session).unwrap()
  assert_eq(undone.paragraph_by_id(pid).unwrap().text, "abc")
  assert_eq(undone.paragraph_by_id(pid).unwrap().anchors[0].start, 2)
  assert_eq(undone.has_dirty_paragraphs(), false)
}
