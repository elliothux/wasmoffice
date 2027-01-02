///|
fn apply_set_paragraph_style_to_state(
  state : @model.DocumentState,
  paragraph_id : @base.NodeId,
  style_id : String?,
  next_content_rev : @base.ContentRevision,
) -> DocStepResult raise @base.CoreError {
  check_document_mutable(state)
  guard state.paragraph_by_id(paragraph_id) is Some(p) else {
    raise @base.InvalidTarget(
      reason="paragraph not found: \{paragraph_id.value()}",
    )
  }
  if p.readonly_reason is Some(reason) {
    raise @base.UnsupportedConstruct(reason="paragraph is read-only: \{reason}")
  }
  if paragraph_has_full_permission_lock(p) {
    raise @base.UnsupportedConstruct(
      reason="paragraph is locked by w:permStart",
    )
  }
  if style_id is Some(sid) {
    guard !sid.is_empty() && is_valid_xml_text(sid) else {
      raise @base.InvalidTarget(reason="invalid style_id '\{sid}'")
    }
  }
  let updated = p.with_props(
    content_rev=next_content_rev,
    style_id~,
    num_id=p.num_id,
    ilvl=p.ilvl,
    dirty=true,
  )
  let existing = state.paragraphs().get_by_id(paragraph_id).unwrap()
  let next_seq = state
    .paragraphs()
    .update_by_id(paragraph_id, existing.rev.next(), p.text.length(), updated)
  let (dp0, dc0) = state.dirty_state()
  let (dp, dc) = @model.mark_dirty_pair(dp0, dc0, paragraph_id)
  let next_state = state.with_structural_transition(
    paragraphs=next_seq,
    content_rev=next_content_rev,
    last_changed_paragraph_ids=ReadOnlyArray::from_array([paragraph_id]),
    dirty_paragraphs=dp,
    dirty_count=dc,
  )
  let h = DigestHasher::new()
  h.write_string("doc-para-style-v1")
  h.write_u64(paragraph_id.value())
  h.write_opt_string(style_id)
  {
    next_state,
    normalized_text: "",
    delta_digest: h.finish(),
    mutates_content: true,
    bytes_delta: 0,
  }
}

///|
fn apply_set_paragraph_list_to_state(
  state : @model.DocumentState,
  paragraph_id : @base.NodeId,
  num_id : Int32?,
  ilvl : Int32?,
  next_content_rev : @base.ContentRevision,
) -> DocStepResult raise @base.CoreError {
  check_document_mutable(state)
  guard state.paragraph_by_id(paragraph_id) is Some(p) else {
    raise @base.InvalidTarget(
      reason="paragraph not found: \{paragraph_id.value()}",
    )
  }
  if p.readonly_reason is Some(reason) {
    raise @base.UnsupportedConstruct(reason="paragraph is read-only: \{reason}")
  }
  if paragraph_has_full_permission_lock(p) {
    raise @base.UnsupportedConstruct(
      reason="paragraph is locked by w:permStart",
    )
  }
  let resolved_ilvl : Int32? = match num_id {
    None => None
    Some(nid) => {
      guard nid >= 0 else {
        raise @base.InvalidTarget(reason="num_id must be >= 0, got \{nid}")
      }
      let lvl = ilvl.unwrap_or(0)
      guard lvl >= 0 && lvl <= 8 else {
        raise @base.InvalidTarget(reason="ilvl must be in 0..=8, got \{lvl}")
      }
      Some(lvl)
    }
  }
  let updated = p.with_props(
    content_rev=next_content_rev,
    style_id=p.style_id,
    num_id~,
    ilvl=resolved_ilvl,
    dirty=true,
  )
  let existing = state.paragraphs().get_by_id(paragraph_id).unwrap()
  let next_seq = state
    .paragraphs()
    .update_by_id(paragraph_id, existing.rev.next(), p.text.length(), updated)
  let (dp0, dc0) = state.dirty_state()
  let (dp, dc) = @model.mark_dirty_pair(dp0, dc0, paragraph_id)
  let next_state = state.with_structural_transition(
    paragraphs=next_seq,
    content_rev=next_content_rev,
    last_changed_paragraph_ids=ReadOnlyArray::from_array([paragraph_id]),
    dirty_paragraphs=dp,
    dirty_count=dc,
  )
  let h = DigestHasher::new()
  h.write_string("doc-para-list-v1")
  h.write_u64(paragraph_id.value())
  match num_id {
    Some(n) => {
      h.write_bool(true)
      h.write_int(n)
    }
    None => h.write_bool(false)
  }
  match resolved_ilvl {
    Some(l) => {
      h.write_bool(true)
      h.write_int(l)
    }
    None => h.write_bool(false)
  }
  {
    next_state,
    normalized_text: "",
    delta_digest: h.finish(),
    mutates_content: true,
    bytes_delta: 0,
  }
}

///|
fn split_runs_with_format(
  p : @model.Paragraph,
  start : Int32,
  end : Int32,
  patch : @model.RunFormat,
) -> ReadOnlyArray[@model.RunSlice] raise @base.CoreError {
  let source_runs : ReadOnlyArray[@model.RunSlice] = if p.runs.is_empty() &&
    !p.text.is_empty() {
    ReadOnlyArray::from_array([
      @model.RunSlice::new(
        start=0,
        end=p.text.length(),
        text=p.text,
        origin=@model.InsertedAt(offset=p.insert_end_offset),
        modified=true,
      ),
    ])
  } else {
    p.runs
  }
  let out : Array[@model.RunSlice] = []
  for r in source_runs {
    if r.end <= start || r.start >= end {
      out.push(r)
      continue
    }
    if r.start < start {
      let left_len = start - r.start
      out.push(
        @model.RunSlice::new(
          start=r.start,
          end=start,
          text=r.text.unsafe_substring(start=0, end=left_len),
          origin=r.origin,
          rpr_node_id=r.rpr_node_id,
          container_xml_id=r.container_xml_id,
          modified=r.modified,
          format=r.format,
          format_dirty=r.format_dirty,
        ),
      )
    }
    let mid_s = if r.start > start { r.start } else { start }
    let mid_e = if r.end < end { r.end } else { end }
    out.push(
      @model.RunSlice::new(
        start=mid_s,
        end=mid_e,
        text=r.text.unsafe_substring(start=mid_s - r.start, end=mid_e - r.start),
        origin=r.origin,
        rpr_node_id=r.rpr_node_id,
        container_xml_id=r.container_xml_id,
        modified=true,
        format=r.format.apply_patch(patch),
        format_dirty=true,
      ),
    )
    if r.end > end {
      out.push(
        @model.RunSlice::new(
          start=end,
          end=r.end,
          text=r.text.unsafe_substring(start=end - r.start, end=r.text.length()),
          origin=r.origin,
          rpr_node_id=r.rpr_node_id,
          container_xml_id=r.container_xml_id,
          modified=r.modified,
          format=r.format,
          format_dirty=r.format_dirty,
        ),
      )
    }
  }
  ReadOnlyArray::from_array(out)
}

///|
fn apply_set_run_format_to_state(
  state : @model.DocumentState,
  paragraph_id : @base.NodeId,
  start_offset : Int32,
  end_offset : Int32,
  bold : Bool?,
  italic : Bool?,
  color_hex : String?,
  next_content_rev : @base.ContentRevision,
) -> DocStepResult raise @base.CoreError {
  check_document_mutable(state)
  guard state.paragraph_by_id(paragraph_id) is Some(p) else {
    raise @base.InvalidTarget(
      reason="paragraph not found: \{paragraph_id.value()}",
    )
  }
  if p.readonly_reason is Some(reason) {
    raise @base.UnsupportedConstruct(reason="paragraph is read-only: \{reason}")
  }
  let len = p.text.length()
  guard start_offset >= 0 && end_offset >= start_offset && end_offset <= len else {
    raise @base.OutOfBounds(index=end_offset, len~)
  }
  guard is_utf16_boundary(p.text, start_offset) &&
    is_utf16_boundary(p.text, end_offset) else {
    raise @base.InvalidTarget(
      reason="format range [\{start_offset}, \{end_offset}) splits a UTF-16 surrogate pair",
    )
  }
  let normalized_color = match color_hex {
    Some(c) => Some(normalize_color_hex(c))
    None => None
  }
  for span in p.protected_spans {
    if span.kind == @model.PermissionRange &&
      edit_overlaps_range(start_offset, end_offset, span.start, span.end) {
      raise @base.UnsupportedConstruct(
        reason="format range overlaps protected w:permStart span '\{span.label}'",
      )
    }
  }
  let patch = @model.RunFormat::new(bold~, italic~, color_hex=normalized_color)
  let next_runs = split_runs_with_format(p, start_offset, end_offset, patch)
  let updated = p.with_edit(
    content_rev=next_content_rev,
    text=p.text,
    runs=next_runs,
    anchors=p.anchors,
    protected_spans=p.protected_spans,
    dirty=true,
  )
  let existing = state.paragraphs().get_by_id(paragraph_id).unwrap()
  let next_seq = state
    .paragraphs()
    .update_by_id(paragraph_id, existing.rev.next(), len, updated)
  let (dp0, dc0) = state.dirty_state()
  let (dp, dc) = @model.mark_dirty_pair(dp0, dc0, paragraph_id)
  let next_state = state.with_structural_transition(
    paragraphs=next_seq,
    content_rev=next_content_rev,
    last_changed_paragraph_ids=ReadOnlyArray::from_array([paragraph_id]),
    dirty_paragraphs=dp,
    dirty_count=dc,
  )
  let h = DigestHasher::new()
  h.write_string("doc-run-format-v1")
  h.write_u64(paragraph_id.value())
  h.write_int(start_offset)
  h.write_int(end_offset)
  h.write_opt_string(normalized_color)
  match bold {
    Some(b) => {
      h.write_bool(true)
      h.write_bool(b)
    }
    None => h.write_bool(false)
  }
  match italic {
    Some(it) => {
      h.write_bool(true)
      h.write_bool(it)
    }
    None => h.write_bool(false)
  }
  {
    next_state,
    normalized_text: "",
    delta_digest: h.finish(),
    mutates_content: true,
    bytes_delta: 0,
  }
}

///|
/// Atomically set, update, or remove `<w:pPr><w:pStyle w:val="..."/>` on `paragraph_id`.
pub fn set_paragraph_style(
  session : DocumentSession,
  paragraph_id : @base.NodeId,
  style_id : String?,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget~ : @base.Budget = default_budget(),
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @model.DocumentState raise @base.CoreError {
  let outcome = session.tx.commit(
    required_permission=@base.Permission::EditContent,
    permissions~,
    budget~,
    cancel~,
    (state, next_content_rev, _usage, inner_cancel) => {
      inner_cancel.check()
      let step = apply_set_paragraph_style_to_state(
        state, paragraph_id, style_id, next_content_rev,
      )
      @transaction.DomainDraft::new(
        next_state=step.next_state,
        change=SetParagraphStyle(paragraph_id~, style_id~),
        semantic_delta_digest=step.delta_digest,
        mutates_content=true,
        ops_used=1,
        nodes_delta=0,
        bytes_delta=0,
        resources_delta=0,
      )
    },
  )
  session.last_changed_ids = ReadOnlyArray::from_array([paragraph_id])
  session.last_layout_change = FullResync
  outcome.snapshot().state()
}

///|
/// Atomically set, update, or remove `<w:pPr><w:numPr>` list numbering on `paragraph_id`.
pub fn set_paragraph_list(
  session : DocumentSession,
  paragraph_id : @base.NodeId,
  num_id : Int32?,
  ilvl : Int32?,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget~ : @base.Budget = default_budget(),
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @model.DocumentState raise @base.CoreError {
  let outcome = session.tx.commit(
    required_permission=@base.Permission::EditContent,
    permissions~,
    budget~,
    cancel~,
    (state, next_content_rev, _usage, inner_cancel) => {
      inner_cancel.check()
      let step = apply_set_paragraph_list_to_state(
        state, paragraph_id, num_id, ilvl, next_content_rev,
      )
      @transaction.DomainDraft::new(
        next_state=step.next_state,
        change=SetParagraphList(paragraph_id~, num_id~, ilvl~),
        semantic_delta_digest=step.delta_digest,
        mutates_content=true,
        ops_used=1,
        nodes_delta=0,
        bytes_delta=0,
        resources_delta=0,
      )
    },
  )
  session.last_changed_ids = ReadOnlyArray::from_array([paragraph_id])
  session.last_layout_change = FullResync
  outcome.snapshot().state()
}

///|
/// Atomically update bold, italic, and color formatting across UTF-16 range
/// `[start_offset, end_offset)` of `paragraph_id`.
pub fn set_run_format(
  session : DocumentSession,
  paragraph_id : @base.NodeId,
  start_offset : Int32,
  end_offset : Int32,
  bold~ : Bool? = None,
  italic~ : Bool? = None,
  color_hex~ : String? = None,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget~ : @base.Budget = default_budget(),
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @model.DocumentState raise @base.CoreError {
  if start_offset == end_offset &&
    bold is None &&
    italic is None &&
    color_hex is None {
    cancel.check()
    session.last_layout_change = None
    return session.tx.state()
  }
  let outcome = session.tx.commit(
    required_permission=@base.Permission::EditContent,
    permissions~,
    budget~,
    cancel~,
    (state, next_content_rev, _usage, inner_cancel) => {
      inner_cancel.check()
      let step = apply_set_run_format_to_state(
        state, paragraph_id, start_offset, end_offset, bold, italic, color_hex, next_content_rev,
      )
      @transaction.DomainDraft::new(
        next_state=step.next_state,
        change=SetRunFormat(
          paragraph_id~,
          start_offset~,
          end_offset~,
          bold~,
          italic~,
          color_hex~,
        ),
        semantic_delta_digest=step.delta_digest,
        mutates_content=true,
        ops_used=1,
        nodes_delta=0,
        bytes_delta=0,
        resources_delta=0,
      )
    },
  )
  session.last_changed_ids = ReadOnlyArray::from_array([paragraph_id])
  session.last_layout_change = FullResync
  outcome.snapshot().state()
}
