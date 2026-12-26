///|
/// Restricted PDF collaboration engine bound to one immutable source generation.
pub struct PdfCollabEngine {
  replica_id : String
  allowed_scopes : Array[PdfScope]
  mut generation : String
  mut shared_writes_active : Bool
  mut signed_locked : Bool
  mut history_stripped : Bool
  pages : Map[String, PdfPageGeometry]
  field_defs : Map[String, PdfFormFieldDef]
  accepted : Map[String, PdfLogOp]
  quarantine : Map[String, PdfLogOp]
  mut op_order : Array[String]
  annotations : Map[String, HighlightAnnotation]
  replies : Map[String, AnnotationReply]
  widgets : Map[String, PdfWidgetState]
  field_candidates : Map[String, Array[FieldValueCandidate]]
  resolved_orphans : Map[String, Bool]
  resolved_fields : Map[String, FieldValueCandidate]
  attachments : Map[String, PdfAttachmentRef]
}

///|
pub fn PdfCollabEngine::new(
  replica_id : String,
  generation : String,
  pages : Array[PdfPageGeometry],
  fields : Array[PdfFormFieldDef],
  scopes~ : Array[PdfScope] = [Annotations, Forms],
  shared_writes_active~ : Bool = true,
  signed_locked~ : Bool = false,
) -> PdfCollabEngine raise PptxPdfError {
  let page_map : Map[String, PdfPageGeometry] = Map([])
  for p in pages {
    p.validate()
    page_map[p.page_id] = p
  }
  let def_map : Map[String, PdfFormFieldDef] = Map([])
  let widget_map : Map[String, PdfWidgetState] = Map([])
  let mut widget_count = 0
  for f in fields {
    widget_count = widget_count + f.widget_ids.length()
    guard widget_count <= PdfMaxFormWidgets else {
      raise PptxPdfError(
        code=LimitExceeded,
        message="PDF form widget count exceeds limit \{PdfMaxFormWidgets}",
      )
    }
    def_map[f.field_id] = f
    let init_val = match f.kind {
      Text => TextValue("")
      Checkbox => BoolValue(false)
      Radio | Choice => ChoiceValue("")
    }
    for wid in f.widget_ids {
      guard !widget_map.contains(wid) else {
        raise PptxPdfError(
          code=Conflict,
          message="Duplicate PDF widget ID '\{wid}'",
        )
      }
      widget_map[wid] = {
        widget_id: wid,
        field_id: f.field_id,
        value: init_val,
        appearance: "",
      }
    }
  }
  {
    replica_id,
    allowed_scopes: scopes.copy(),
    generation,
    shared_writes_active,
    signed_locked,
    history_stripped: false,
    pages: page_map,
    field_defs: def_map,
    accepted: Map([]),
    quarantine: Map([]),
    op_order: [],
    annotations: Map([]),
    replies: Map([]),
    widgets: widget_map,
    field_candidates: Map([]),
    resolved_orphans: Map([]),
    resolved_fields: Map([]),
    attachments: Map([]),
  }
}

///|
pub fn PdfCollabEngine::generation(self : PdfCollabEngine) -> String {
  self.generation
}

///|
pub fn PdfCollabEngine::is_shared_writes_active(self : PdfCollabEngine) -> Bool {
  self.shared_writes_active
}

///|
pub fn PdfCollabEngine::set_shared_writes_active(
  self : PdfCollabEngine,
  active : Bool,
) -> Unit {
  self.shared_writes_active = active
}

///|
pub fn PdfCollabEngine::is_signed_locked(self : PdfCollabEngine) -> Bool {
  self.signed_locked
}

///|
pub fn PdfCollabEngine::is_history_stripped(self : PdfCollabEngine) -> Bool {
  self.history_stripped
}

///|
pub fn PdfCollabEngine::accepted_count(self : PdfCollabEngine) -> Int32 {
  self.accepted.length()
}

///|
pub fn PdfCollabEngine::get_annotation(
  self : PdfCollabEngine,
  annotation_id : String,
) -> HighlightAnnotation? {
  self.annotations.get(annotation_id)
}

///|
pub fn PdfCollabEngine::get_widget(
  self : PdfCollabEngine,
  widget_id : String,
) -> PdfWidgetState? {
  self.widgets.get(widget_id)
}

///|
pub fn PdfCollabEngine::get_field_candidates(
  self : PdfCollabEngine,
  field_id : String,
) -> Array[FieldValueCandidate] {
  self.field_candidates.get(field_id).unwrap_or([]).copy()
}

///|
fn contains_forbidden_script(s : String) -> Bool {
  let lower = s.to_lower()
  lower.contains("javascript:") ||
  lower.contains("/javascript") ||
  lower.contains("/js ") ||
  lower.contains("/js(") ||
  lower.contains("/js<") ||
  lower.contains("/openaction") ||
  lower.contains("<script")
}

///|
fn PdfCollabEngine::check_generation(
  self : PdfCollabEngine,
  gen : String,
) -> Unit raise PptxPdfError {
  guard gen == self.generation else {
    raise PptxPdfError(
      code=WrongGeneration,
      message="Expected generation '\{self.generation}', got '\{gen}'",
    )
  }
}

///|
fn PdfCollabEngine::check_scope(
  self : PdfCollabEngine,
  scope : PdfScope,
) -> Unit raise PptxPdfError {
  if !self.allowed_scopes.iter().any(s => s == scope) {
    raise PptxPdfError(
      code=Forbidden,
      message="Missing required PDF scope '\{scope.as_str()}'",
    )
  }
}

///|
/// Default-deny gate for non-collaborative PDF structural/body/signing/redaction writes.
pub fn PdfCollabEngine::check_write_allowed(
  self : PdfCollabEngine,
  kind : PdfWriteKind,
) -> Unit raise PptxPdfError {
  match kind {
    Annotation => {
      guard !self.signed_locked else {
        raise PptxPdfError(
          code=Forbidden,
          message="Signature-restricted PDF is read-only",
        )
      }
      self.check_scope(Annotations)
    }
    FormField => {
      guard !self.signed_locked else {
        raise PptxPdfError(
          code=Forbidden,
          message="Signature-restricted PDF is read-only",
        )
      }
      self.check_scope(Forms)
    }
    ScriptAction =>
      raise PptxPdfError(
        code=Forbidden,
        message="Embedded PDF JS actions and scripts are forbidden",
      )
    BodyText | PageSwap | PageRotate | CertificateSign | PermanentRedaction =>
      if self.shared_writes_active {
        raise PptxPdfError(
          code=Forbidden,
          message="Structural, body, signing, and redaction edits are denied during active shared writes",
        )
      } else if self.signed_locked {
        raise PptxPdfError(
          code=Forbidden,
          message="Signature-restricted PDF is read-only",
        )
      }
  }
}

///|
/// Validates a form field value against its definition atomically before mutation.
fn validate_form_write(
  def : PdfFormFieldDef,
  value : PdfFormValue,
  appearance : String,
  action_script : String,
) -> Unit raise PptxPdfError {
  guard !def.has_script_action && action_script.is_empty() else {
    raise PptxPdfError(
      code=Forbidden,
      message="Embedded JS actions/scripts are forbidden on field '\{def.field_id}'",
    )
  }
  guard !contains_forbidden_script(appearance) else {
    raise PptxPdfError(
      code=Forbidden,
      message="Forbidden script token in appearance for field '\{def.field_id}'",
    )
  }
  guard !def.read_only else {
    raise PptxPdfError(
      code=Forbidden,
      message="PDF form field '\{def.field_id}' is read-only",
    )
  }
  match (def.kind, value) {
    (Text, TextValue(s)) => {
      guard !contains_forbidden_script(s) else {
        raise PptxPdfError(
          code=Forbidden,
          message="Forbidden script content in text field '\{def.field_id}'",
        )
      }
      let limit = if def.max_length > 0 {
        def.max_length
      } else {
        PdfMaxFieldTextLen
      }
      guard s.length() <= limit else {
        raise PptxPdfError(
          code=LimitExceeded,
          message="Text value length \{s.length()} exceeds maxLength \{limit}",
        )
      }
    }
    (Checkbox, BoolValue(_)) => ()
    (Radio, ChoiceValue(opt)) => {
      guard def.valid_options.iter().any(o => o == opt) else {
        raise PptxPdfError(
          code=Unsupported,
          message="Invalid radio option '\{opt}' for field '\{def.field_id}'",
        )
      }
    }
    (Choice, ChoiceValue(opt)) =>
      if !def.allow_custom_value {
        guard def.valid_options.iter().any(o => o == opt) else {
          raise PptxPdfError(
            code=Unsupported,
            message="Invalid choice option '\{opt}' for field '\{def.field_id}'",
          )
        }
      } else {
        guard !contains_forbidden_script(opt) else {
          raise PptxPdfError(
            code=Forbidden,
            message="Forbidden script content in choice field '\{def.field_id}'",
          )
        }
        let limit = if def.max_length > 0 {
          def.max_length
        } else {
          PdfMaxFieldTextLen
        }
        guard opt.length() <= limit else {
          raise PptxPdfError(
            code=LimitExceeded,
            message="Choice value length \{opt.length()} exceeds maxLength \{limit}",
          )
        }
      }
    _ =>
      raise PptxPdfError(
        code=Unsupported,
        message="Form value type does not match field '\{def.field_id}' kind",
      )
  }
}

///|
/// Validates and registers a generation-bound PDF attachment.
pub fn PdfCollabEngine::attach_asset(
  self : PdfCollabEngine,
  att : PdfAttachmentRef,
) -> Unit raise PptxPdfError {
  self.check_generation(att.generation)
  let norm = att.sha256.to_lower()
  guard is_valid_sha256_hex(norm) else {
    raise PptxPdfError(
      code=Unsupported,
      message="Invalid SHA-256 digest for PDF attachment",
    )
  }
  guard att.byte_len >= 0L && att.byte_len <= PptxMaxAssetBytes else {
    raise PptxPdfError(
      code=LimitExceeded,
      message="PDF attachment size exceeds limit",
    )
  }
  self.attachments[norm] = {
    generation: att.generation,
    sha256: norm,
    byte_len: att.byte_len,
  }
}

///|
fn PdfCollabEngine::is_causal_ancestor(
  self : PdfCollabEngine,
  maybe_anc : String,
  op_key : String,
) -> Bool {
  if maybe_anc == op_key {
    return true
  }
  let visited : Map[String, Bool] = Map([])
  let stack : Array[String] = [op_key]
  while !stack.is_empty() {
    let cur = stack.pop().unwrap()
    if visited.contains(cur) {
      continue
    }
    visited[cur] = true
    match self.accepted.get(cur) {
      Some(op) =>
        for p in op.preds {
          let pk = p.key()
          if pk == maybe_anc {
            return true
          }
          if !visited.contains(pk) {
            stack.push(pk)
          }
        }
      None => ()
    }
  }
  false
}

///|
fn PdfCollabEngine::compute_topo_order(self : PdfCollabEngine) -> Array[String] {
  let indegree : Map[String, Int32] = Map([])
  let children : Map[String, Array[String]] = Map([])
  for key, op in self.accepted {
    let mut deg = 0
    for pred in op.preds {
      let pk = pred.key()
      if self.accepted.contains(pk) {
        deg = deg + 1
        match children.get(pk) {
          Some(list) => list.push(key)
          None => children[pk] = [key]
        }
      }
    }
    indegree[key] = deg
  }
  let ready : Array[String] = []
  for key, deg in indegree {
    if deg == 0 {
      ready.push(key)
    }
  }
  let result : Array[String] = []
  while !ready.is_empty() {
    let mut best = 0
    for i in 1..<ready.length() {
      let a = self.accepted.get(ready[i]).unwrap()
      let b = self.accepted.get(ready[best]).unwrap()
      if @crdt.compare_causal_key(a.lamport, a.id, b.lamport, b.id) < 0 {
        best = i
      }
    }
    let chosen = ready.remove(best)
    result.push(chosen)
    match children.get(chosen) {
      Some(kids) =>
        for kid in kids {
          let nd = indegree.get(kid).unwrap() - 1
          indegree[kid] = nd
          if nd == 0 {
            ready.push(kid)
          }
        }
      None => ()
    }
  }
  result
}

///|
fn PdfCollabEngine::rebuild_projection(
  self : PdfCollabEngine,
) -> Unit raise PptxPdfError {
  self.annotations.clear()
  self.replies.clear()
  self.field_candidates.clear()
  // Reset widgets to default before replaying accepted ops in canonical order.
  for fid, def in self.field_defs {
    let init_val = match def.kind {
      Text => TextValue("")
      Checkbox => BoolValue(false)
      Radio | Choice => ChoiceValue("")
    }
    for wid in def.widget_ids {
      self.widgets[wid] = {
        widget_id: wid,
        field_id: fid,
        value: init_val,
        appearance: "",
      }
    }
  }
  let order = self.compute_topo_order()
  self.op_order = order
  let deleted_tombstones : Map[String, String] = Map([])
  for key in order {
    let op = self.accepted.get(key).unwrap()
    match op.kind {
      AddHighlight(target~, text_anchor~, color~, from_viewport~) => {
        let geom = self.pages.get(target.page_id).unwrap()
        let user_quads = if from_viewport {
          geom.viewport_quads_to_user(target.quad_points)
        } else {
          geom.validate_user_quads(target.quad_points)
          target.quad_points.copy()
        }
        if !self.annotations.contains(target.annotation_id) {
          let del_by = deleted_tombstones
            .get(target.annotation_id)
            .unwrap_or("")
          self.annotations[target.annotation_id] = {
            annotation_id: target.annotation_id,
            generation: op.generation,
            page_id: target.page_id,
            quad_points: user_quads,
            text_anchor,
            color,
            author_id: op.author_id,
            op_id: key,
            lamport: op.lamport,
            deleted: !del_by.is_empty(),
            deleted_by: del_by,
          }
        }
      }
      AddReply(reply_id~, parent_id~, page_id~, text~) =>
        if !self.replies.contains(reply_id) {
          self.replies[reply_id] = {
            reply_id,
            parent_id,
            page_id,
            generation: op.generation,
            author_id: op.author_id,
            text,
            op_id: op.id,
            lamport: op.lamport,
          }
        }
      DeleteAnnotation(annotation_id~, page_id~) => {
        deleted_tombstones[annotation_id] = op.author_id
        match self.annotations.get(annotation_id) {
          Some(ann) if ann.page_id == page_id => {
            ann.deleted = true
            ann.deleted_by = op.author_id
          }
          _ => ()
        }
      }
      SetFormField(field_id~, value~, appearance~, action_script~) => {
        let def = self.field_defs.get(field_id).unwrap()
        validate_form_write(def, value, appearance, action_script)
        let existing = self.field_candidates.get(field_id).unwrap_or([])
        let surviving : Array[FieldValueCandidate] = []
        for cand in existing {
          if !self.is_causal_ancestor(cand.op_id.key(), key) {
            surviving.push(cand)
          }
        }
        surviving.push({
          op_id: op.id,
          lamport: op.lamport,
          author_id: op.author_id,
          value,
          appearance,
        })
        // Sort deterministically by causal key.
        surviving.sort_by((a, b) => {
          @crdt.compare_causal_key(a.lamport, a.op_id, b.lamport, b.op_id)
        })
        self.field_candidates[field_id] = surviving
        // Apply leading candidate atomically across ALL widgets of this logical field.
        let lead = surviving[0]
        for wid in def.widget_ids {
          self.widgets[wid] = {
            widget_id: wid,
            field_id,
            value: lead.value,
            appearance: lead.appearance,
          }
        }
      }
      AttemptRestrictedWrite(..) => ()
    }
  }
  // Apply any explicit field conflict resolutions on top.
  for fid, resolved in self.resolved_fields {
    self.field_candidates[fid] = [resolved]
    match self.field_defs.get(fid) {
      Some(def) =>
        for wid in def.widget_ids {
          self.widgets[wid] = {
            widget_id: wid,
            field_id: fid,
            value: resolved.value,
            appearance: resolved.appearance,
          }
        }
      None => ()
    }
  }
}

///|
/// Validates and integrates one PDF collaboration op atomically.
/// Wrong-generation writes, forbidden structural/body/signing/redaction writes,
/// invalid coordinates, and invalid form writes leave state untouched.
pub fn PdfCollabEngine::submit_op(
  self : PdfCollabEngine,
  op : PdfLogOp,
) -> Bool raise PptxPdfError {
  self.check_generation(op.generation)
  let key = op.id.key()
  if self.accepted.get(key) is Some(existing) {
    if existing == op {
      return false
    }
    raise PptxPdfError(
      code=Conflict,
      message="Duplicate PDF opId '\{key}' with conflicting payload",
    )
  }
  match op.kind {
    AddHighlight(target~, ..) => {
      self.check_write_allowed(Annotation)
      self.check_generation(target.generation)
      guard self.annotations.length() < PdfMaxAnnotations else {
        raise PptxPdfError(
          code=LimitExceeded,
          message="Annotation count exceeds limit \{PdfMaxAnnotations}",
        )
      }
      let geom = match self.pages.get(target.page_id) {
        Some(g) => g
        None =>
          raise PptxPdfError(
            code=Unsupported,
            message="Unknown PDF page '\{target.page_id}' in generation '\{self.generation}'",
          )
      }
      match op.kind {
        AddHighlight(from_viewport~, ..) =>
          if from_viewport {
            let _ = geom.viewport_quads_to_user(target.quad_points)
          } else {
            geom.validate_user_quads(target.quad_points)
          }
        _ => ()
      }
    }
    AddReply(page_id~, text~, ..) => {
      self.check_write_allowed(Annotation)
      guard self.pages.contains(page_id) else {
        raise PptxPdfError(
          code=Unsupported,
          message="Unknown PDF page '\{page_id}'",
        )
      }
      guard !contains_forbidden_script(text) else {
        raise PptxPdfError(
          code=Forbidden,
          message="Forbidden script content in annotation reply",
        )
      }
    }
    DeleteAnnotation(page_id~, ..) => {
      self.check_write_allowed(Annotation)
      guard self.pages.contains(page_id) else {
        raise PptxPdfError(
          code=Unsupported,
          message="Unknown PDF page '\{page_id}'",
        )
      }
    }
    SetFormField(field_id~, value~, appearance~, action_script~) => {
      self.check_write_allowed(FormField)
      let def = match self.field_defs.get(field_id) {
        Some(d) => d
        None =>
          raise PptxPdfError(
            code=Unsupported,
            message="Unknown PDF form field '\{field_id}'",
          )
      }
      validate_form_write(def, value, appearance, action_script)
    }
    AttemptRestrictedWrite(kind~) => {
      self.check_write_allowed(kind)
      raise PptxPdfError(
        code=Forbidden,
        message="Restricted PDF write must execute on an isolated copy outside collaboration replay",
      )
    }
  }
  let mut all_preds = true
  for pred in op.preds {
    if !self.accepted.contains(pred.key()) {
      all_preds = false
      break
    }
  }
  if !all_preds {
    self.quarantine[key] = op
    return false
  }
  self.accepted[key] = op
  let mut progress = true
  while progress {
    progress = false
    let ready : Array[String] = []
    for qk, qop in self.quarantine {
      if qop.preds.iter().all(p => self.accepted.contains(p.key())) {
        ready.push(qk)
      }
    }
    for qk in ready {
      let qop = self.quarantine.get(qk).unwrap()
      self.quarantine.remove(qk)
      self.accepted[qk] = qop
      progress = true
    }
  }
  self.rebuild_projection()
  true
}

///|
/// Returns replies sorted deterministically by `parent_id`, then causal key.
pub fn PdfCollabEngine::ordered_replies(
  self : PdfCollabEngine,
) -> Array[AnnotationReply] {
  let list = self.replies.values().to_array()
  list.sort_by((a, b) => {
    let pcmp = a.parent_id.compare(b.parent_id)
    if pcmp != 0 {
      pcmp
    } else {
      @crdt.compare_causal_key(a.lamport, a.op_id, b.lamport, b.op_id)
    }
  })
  list
}

///|
/// Finds replies whose parent annotation or ancestor reply was deleted or missing.
pub fn PdfCollabEngine::orphaned_threads(
  self : PdfCollabEngine,
) -> Array[OrphanThreadRecord] {
  let out : Array[OrphanThreadRecord] = []
  for r in self.ordered_replies() {
    if self.resolved_orphans.contains(r.reply_id) {
      continue
    }
    let mut cur = r.parent_id
    let mut steps = 0
    let mut orphan_reason = ""
    while steps < 64 {
      match self.annotations.get(cur) {
        Some(ann) => {
          if ann.deleted {
            orphan_reason = "parent-annotation-deleted"
          }
          break
        }
        None =>
          match self.replies.get(cur) {
            Some(parent_reply) => {
              cur = parent_reply.parent_id
              steps = steps + 1
            }
            None => {
              orphan_reason = "parent-missing"
              break
            }
          }
      }
    }
    if !orphan_reason.is_empty() {
      out.push({
        reply_id: r.reply_id,
        parent_id: r.parent_id,
        page_id: r.page_id,
        reason: orphan_reason,
      })
    }
  }
  out
}

///|
pub fn PdfCollabEngine::resolve_orphan_thread(
  self : PdfCollabEngine,
  reply_id : String,
) -> Unit {
  self.resolved_orphans[reply_id] = true
}

///|
/// Returns IDs of logical form fields that have multiple concurrent distinct values.
pub fn PdfCollabEngine::conflicted_fields(
  self : PdfCollabEngine,
) -> Array[String] {
  let out : Array[String] = []
  let keys = self.field_candidates.keys().to_array()
  keys.sort()
  for fid in keys {
    let cands = self.field_candidates.get(fid).unwrap_or([])
    let seen : Array[(PdfFormValue, String)] = []
    for c in cands {
      if !seen.iter().any(p => p.0 == c.value && p.1 == c.appearance) {
        seen.push((c.value, c.appearance))
      }
    }
    if seen.length() > 1 {
      out.push(fid)
    }
  }
  out
}

///|
pub fn PdfCollabEngine::resolve_field_conflict(
  self : PdfCollabEngine,
  field_id : String,
  chosen_index : Int32,
) -> Unit raise PptxPdfError {
  let cands = self.field_candidates.get(field_id).unwrap_or([])
  guard chosen_index >= 0 && chosen_index < cands.length() else {
    raise PptxPdfError(
      code=Unsupported,
      message="Invalid candidate index \{chosen_index} for field '\{field_id}'",
    )
  }
  let chosen = cands[chosen_index]
  self.resolved_fields[field_id] = chosen
  self.field_candidates[field_id] = [chosen]
  match self.field_defs.get(field_id) {
    Some(def) =>
      for wid in def.widget_ids {
        self.widgets[wid] = {
          widget_id: wid,
          field_id,
          value: chosen.value,
          appearance: chosen.appearance,
        }
      }
    None => ()
  }
}

///|
pub fn PdfCollabEngine::has_blocking_conflicts(self : PdfCollabEngine) -> Bool {
  !self.orphaned_threads().is_empty() || !self.conflicted_fields().is_empty()
}

///|
pub fn PdfCollabEngine::export_status(
  self : PdfCollabEngine,
) -> PdfExportStatus {
  let orphans = self.orphaned_threads()
  let fields = self.conflicted_fields()
  let blocking = !orphans.is_empty() || !fields.is_empty()
  {
    generation: self.generation,
    can_export_lossless: orphans.is_empty(),
    can_save_authoritative: !blocking,
    has_blocking_conflicts: blocking,
    orphaned_threads: orphans,
    conflicted_fields: fields,
    history_stripped: self.history_stripped,
    signed_locked: self.signed_locked,
  }
}

///|
/// Controlled generation replacement executed ONLY after closing shared writes.
/// Never auto-migrates prior generation state. Redaction strips all prior history.
pub fn PdfCollabEngine::replace_generation(
  self : PdfCollabEngine,
  new_generation : String,
  new_pages : Array[PdfPageGeometry],
  new_fields : Array[PdfFormFieldDef],
  reason : PdfReplacementReason,
  lock_signed~ : Bool = false,
) -> Unit raise PptxPdfError {
  guard !self.shared_writes_active else {
    raise PptxPdfError(
      code=Forbidden,
      message="Close active shared writes before replacing PDF source generation",
    )
  }
  guard !new_generation.is_empty() && new_generation != self.generation else {
    raise PptxPdfError(
      code=Conflict,
      message="Replacement generation must be non-empty and differ from '\{self.generation}'",
    )
  }
  let page_map : Map[String, PdfPageGeometry] = Map([])
  for p in new_pages {
    p.validate()
    page_map[p.page_id] = p
  }
  let def_map : Map[String, PdfFormFieldDef] = Map([])
  let widget_map : Map[String, PdfWidgetState] = Map([])
  for f in new_fields {
    def_map[f.field_id] = f
    let init_val = match f.kind {
      Text => TextValue("")
      Checkbox => BoolValue(false)
      Radio | Choice => ChoiceValue("")
    }
    for wid in f.widget_ids {
      widget_map[wid] = {
        widget_id: wid,
        field_id: f.field_id,
        value: init_val,
        appearance: "",
      }
    }
  }
  self.generation = new_generation
  self.pages.clear()
  for k, v in page_map {
    self.pages[k] = v
  }
  self.field_defs.clear()
  for k, v in def_map {
    self.field_defs[k] = v
  }
  self.widgets.clear()
  for k, v in widget_map {
    self.widgets[k] = v
  }
  // Never auto-migrate old annotations, replies, field states, or attachments.
  self.annotations.clear()
  self.replies.clear()
  self.field_candidates.clear()
  self.resolved_orphans.clear()
  self.resolved_fields.clear()
  self.attachments.clear()
  self.quarantine.clear()
  self.op_order = []
  match reason {
    RedactionReplacement => {
      self.accepted.clear()
      self.history_stripped = true
    }
    SigningReplacement => {
      self.accepted.clear()
      self.signed_locked = lock_signed
    }
    SourceReplaced => self.accepted.clear()
  }
}

///|
/// Returns the prior collaboration history only if not stripped by redaction.
pub fn PdfCollabEngine::export_history_op_keys(
  self : PdfCollabEngine,
) -> Array[String] {
  if self.history_stripped {
    []
  } else {
    self.op_order.copy()
  }
}

///|
/// Canonical deterministic digest for multi-replica convergence verification.
pub fn PdfCollabEngine::canonical_state_digest(
  self : PdfCollabEngine,
) -> String {
  let sb = StringBuilder()
  sb.write_string("gen=\{self.generation};anns={")
  let aids = self.annotations.keys().to_array()
  aids.sort()
  for aid in aids {
    let a = self.annotations.get(aid).unwrap()
    sb.write_string("\{aid}:p=\{a.page_id},del=\{a.deleted},c=\{a.color}|")
  }
  sb.write_string("};replies=[")
  for r in self.ordered_replies() {
    sb.write_string("\{r.parent_id}->\{r.reply_id}:\{r.text}|")
  }
  sb.write_string("];fields={")
  let fids = self.field_defs.keys().to_array()
  fids.sort()
  for fid in fids {
    let cands = self.field_candidates.get(fid).unwrap_or([])
    let parts = cands.map(c => c.value.as_digest() + "@" + c.appearance)
    sb.write_string("\{fid}:[\{parts.join(",")}]|")
  }
  sb.write_string("};blocking=\{self.has_blocking_conflicts()}")
  sb.to_string()
}
