///|
fn parse_pdf_rect(raw : Json) -> @pptx_pdf.PdfRect raise ReplicaError {
  let obj = get_fields(raw)
  {
    x0: opt_num(obj, "x0", 0.0),
    y0: opt_num(obj, "y0", 0.0),
    x1: opt_num(obj, "x1", 612.0),
    y1: opt_num(obj, "y1", 792.0),
  }
}

///|
fn parse_pdf_pages(
  fields : Map[String, Json],
) -> Array[@pptx_pdf.PdfPageGeometry] raise ReplicaError {
  match fields.get("pages") {
    None | Some(Null) =>
      [
        {
          page_id: "p1",
          media_box: { x0: 0.0, y0: 0.0, x1: 612.0, y1: 792.0, },
          crop_box: { x0: 0.0, y0: 0.0, x1: 612.0, y1: 792.0, },
          rotation: 0,
          scale: 1.0,
        },
      ]
    Some(Array(items)) => {
      let pages : Array[@pptx_pdf.PdfPageGeometry] = []
      for item in items {
        let obj = get_fields(item)
        let media_box = match obj.get("mediaBox") {
          Some(r) => parse_pdf_rect(r)
          None => { x0: 0.0, y0: 0.0, x1: 612.0, y1: 792.0, }
        }
        let crop_box = match obj.get("cropBox") {
          Some(r) => parse_pdf_rect(r)
          None => media_box
        }
        pages.push({
          page_id: opt_str(obj, "pageId", "p1"),
          media_box,
          crop_box,
          rotation: opt_int(obj, "rotation", 0),
          scale: opt_num(obj, "scale", 1.0),
        })
      }
      pages
    }
    _ =>
      raise ReplicaError(
        code="invalid-operation",
        message="Invalid pdf pages array",
      )
  }
}

///|
fn parse_pdf_fields(
  fields : Map[String, Json],
) -> Array[@pptx_pdf.PdfFormFieldDef] raise ReplicaError {
  match fields.get("fields") {
    None | Some(Null) => []
    Some(Array(items)) => {
      let defs : Array[@pptx_pdf.PdfFormFieldDef] = []
      for item in items {
        let obj = get_fields(item)
        let kind : @pptx_pdf.PdfFormFieldKind = match
          opt_str(obj, "kind", "text") {
          "text" => Text
          "checkbox" => Checkbox
          "radio" => Radio
          "choice" => Choice
          other =>
            raise ReplicaError(
              code="invalid-operation",
              message="Unknown pdf field kind: \{other}",
            )
        }
        let widget_ids = match obj.get("widgetIds") {
          Some(Array(arr)) =>
            arr.filter_map(w => if w is String(s) { Some(s) } else { None })
          _ => [req_str(obj, "fieldId") + ":w1"]
        }
        let valid_options = match obj.get("validOptions") {
          Some(Array(arr)) =>
            arr.filter_map(o => if o is String(s) { Some(s) } else { None })
          _ => []
        }
        let read_only = obj.get("readOnly") is Some(True)
        let allow_custom = obj.get("allowCustomValue") is Some(True)
        let has_script = obj.get("hasScriptAction") is Some(True)
        defs.push({
          field_id: req_str(obj, "fieldId"),
          kind,
          widget_ids,
          read_only,
          max_length: opt_int(obj, "maxLength", 1024),
          valid_options,
          allow_custom_value: allow_custom,
          has_script_action: has_script,
        })
      }
      defs
    }
    _ =>
      raise ReplicaError(
        code="invalid-operation",
        message="Invalid pdf fields array",
      )
  }
}

///|
fn ReplicaSession::handle_open_session(
  self : ReplicaSession,
  fields : Map[String, Json],
) -> (Json, Array[Bytes]) raise ReplicaError {
  let fmt = req_str(fields, "format").to_lower()
  let replica_id = opt_str(fields, "replicaId", self.replica_id)
  let generation = opt_str(fields, "generation", self.generation)
  let actor_id = opt_str(fields, "actorId", self.actor_id)
  let client_id = opt_u64(fields, "clientId", 1UL)
  self.xlsx = None
  self.docx = None
  self.pptx = None
  self.pdf = None
  self.format = fmt
  self.replica_id = replica_id
  self.generation = generation
  self.actor_id = actor_id
  self.op_counter = 0UL
  self.lamport = 0UL
  match fmt {
    "xlsx" =>
      self.xlsx = Some(@xlsx.XlsxCollabWorkbook::new(replica_id, generation~))
    "docx" =>
      self.docx = Some(
        @docx.DocxCollabDoc::new(
          generation~,
          actor_id~,
          replica_id~,
          client_id~,
        ),
      )
    "pptx" =>
      self.pptx = Some(@pptx_pdf.PptxCollabEngine::new(replica_id, client_id))
    "pdf" => {
      let pages = parse_pdf_pages(fields)
      let fdefs = parse_pdf_fields(fields)
      let signed_locked = fields.get("signedLocked") is Some(True)
      let engine = @pptx_pdf.PdfCollabEngine::new(
        replica_id,
        generation,
        pages,
        fdefs,
        signed_locked~,
      ) catch {
        @pptx_pdf.PptxPdfError(code~, message~) =>
          raise ReplicaError(code=code.as_str(), message~)
      }
      self.pdf = Some(engine)
    }
    _ =>
      raise ReplicaError(
        code="unsupported",
        message="Unsupported collaboration format: \{fmt}",
      )
  }
  self.handle_session_info()
}

///|
fn ReplicaSession::handle_session_info(
  self : ReplicaSession,
) -> (Json, Array[Bytes]) {
  let (digest, can_save, blocked) = match self.format {
    "xlsx" =>
      match self.xlsx {
        Some(wb) => {
          let b = wb.has_blocking_conflicts()
          (wb.state_digest(), !b, b)
        }
        None => ("", true, false)
      }
    "docx" =>
      match self.docx {
        Some(d) => {
          let c = d.can_save()
          ("", c, !c)
        }
        None => ("", true, false)
      }
    "pptx" =>
      match self.pptx {
        Some(p) => {
          let b = !p.conflicts().is_empty()
          (p.canonical_state_digest(), !b, b)
        }
        None => ("", true, false)
      }
    "pdf" =>
      match self.pdf {
        Some(p) => {
          let b = p.has_blocking_conflicts()
          (p.canonical_state_digest(), !b, b)
        }
        None => ("", true, false)
      }
    _ => ("", false, false)
  }
  (
    json_obj([
      ("open", Json(self.format != "")),
      ("format", Json(self.format)),
      ("replicaId", Json(self.replica_id)),
      ("generation", Json(self.generation)),
      ("digest", Json(digest)),
      ("canSave", Json(can_save)),
      ("hasBlockingConflicts", Json(blocked)),
    ]),
    [],
  )
}

///|
fn ReplicaSession::require_xlsx(
  self : ReplicaSession,
) -> @xlsx.XlsxCollabWorkbook raise ReplicaError {
  match self.xlsx {
    Some(wb) => wb
    None =>
      raise ReplicaError(
        code="invalid-operation",
        message="No active xlsx collaboration session",
      )
  }
}

///|
fn ReplicaSession::require_docx(
  self : ReplicaSession,
) -> @docx.DocxCollabDoc raise ReplicaError {
  match self.docx {
    Some(d) => d
    None =>
      raise ReplicaError(
        code="invalid-operation",
        message="No active docx collaboration session",
      )
  }
}

///|
fn ReplicaSession::require_pptx(
  self : ReplicaSession,
) -> @pptx_pdf.PptxCollabEngine raise ReplicaError {
  match self.pptx {
    Some(p) => p
    None =>
      raise ReplicaError(
        code="invalid-operation",
        message="No active pptx collaboration session",
      )
  }
}

///|
fn ReplicaSession::require_pdf(
  self : ReplicaSession,
) -> @pptx_pdf.PdfCollabEngine raise ReplicaError {
  match self.pdf {
    Some(p) => p
    None =>
      raise ReplicaError(
        code="invalid-operation",
        message="No active pdf collaboration session",
      )
  }
}

///|
fn ReplicaSession::handle_xlsx_add_sheet(
  self : ReplicaSession,
  fields : Map[String, Json],
) -> (Json, Array[Bytes]) raise ReplicaError {
  let wb = self.require_xlsx()
  let sheet_id = req_str(fields, "sheetId")
  let name = req_str(fields, "name")
  let initial_rows = opt_int(fields, "initialRows", 100)
  let initial_cols = opt_int(fields, "initialCols", 26)
  wb.add_sheet(sheet_id, name, initial_rows~, initial_cols~) catch {
    @xlsx.XlsxCollabError(code~, message~) =>
      raise ReplicaError(code=code.as_str(), message~)
  }
  (json_obj([("sheetId", Json(sheet_id)), ("name", Json(name))]), [])
}

///|
fn ReplicaSession::handle_xlsx_rename_sheet(
  self : ReplicaSession,
  fields : Map[String, Json],
) -> (Json, Array[Bytes]) raise ReplicaError {
  let wb = self.require_xlsx()
  let sheet_id = req_str(fields, "sheetId")
  let name = req_str(fields, "name")
  wb.rename_sheet(sheet_id, name) catch {
    @xlsx.XlsxCollabError(code~, message~) =>
      raise ReplicaError(code=code.as_str(), message~)
  }
  (json_obj([("sheetId", Json(sheet_id)), ("name", Json(name))]), [])
}

///|
fn ReplicaSession::handle_xlsx_insert_rows(
  self : ReplicaSession,
  fields : Map[String, Json],
) -> (Json, Array[Bytes]) raise ReplicaError {
  let wb = self.require_xlsx()
  let sheet_id = req_str(fields, "sheetId")
  let index = req_int(fields, "index")
  let count = req_int(fields, "count")
  let author_id = opt_str(fields, "authorId", self.actor_id)
  let op = wb.make_insert_run_op(sheet_id, Row, index, count, author_id~) catch {
    @xlsx.XlsxCollabError(code~, message~) =>
      raise ReplicaError(code=code.as_str(), message~)
  }
  let applied = wb.submit_axis_op(op) catch {
    @xlsx.XlsxCollabError(code~, message~) =>
      raise ReplicaError(code=code.as_str(), message~)
  }
  (
    json_obj([("applied", Json(applied)), ("digest", Json(wb.state_digest()))]),
    [],
  )
}

///|
fn ReplicaSession::handle_xlsx_delete_rows(
  self : ReplicaSession,
  fields : Map[String, Json],
) -> (Json, Array[Bytes]) raise ReplicaError {
  let wb = self.require_xlsx()
  let sheet_id = req_str(fields, "sheetId")
  let index = req_int(fields, "index")
  let count = req_int(fields, "count")
  let author_id = opt_str(fields, "authorId", self.actor_id)
  let op = wb.make_delete_axis_op(sheet_id, Row, index, count, author_id~) catch {
    @xlsx.XlsxCollabError(code~, message~) =>
      raise ReplicaError(code=code.as_str(), message~)
  }
  let applied = wb.submit_axis_op(op) catch {
    @xlsx.XlsxCollabError(code~, message~) =>
      raise ReplicaError(code=code.as_str(), message~)
  }
  (
    json_obj([("applied", Json(applied)), ("digest", Json(wb.state_digest()))]),
    [],
  )
}

///|
fn ReplicaSession::handle_xlsx_set_cell(
  self : ReplicaSession,
  fields : Map[String, Json],
) -> (Json, Array[Bytes]) raise ReplicaError {
  let wb = self.require_xlsx()
  let sheet_id = req_str(fields, "sheetId")
  let cell = req_str(fields, "cell")
  let author_id = opt_str(fields, "authorId", self.actor_id)
  let content : @xlsx.CellContent = match fields.get("value") {
    None | Some(Null) => Empty
    Some(Number(n, ..)) => Number(n)
    Some(String(s)) => Text(s)
    Some(True) => Bool(true)
    Some(False) => Bool(false)
    _ =>
      raise ReplicaError(
        code="invalid-operation",
        message="Unsupported xlsx cell value",
      )
  }
  let op = wb.capture_cell_write_a1(sheet_id, cell, content, author_id~) catch {
    @xlsx.XlsxCollabError(code~, message~) =>
      raise ReplicaError(code=code.as_str(), message~)
  }
  let applied = wb.apply_cell_write_op(op) catch {
    @xlsx.XlsxCollabError(code~, message~) =>
      raise ReplicaError(code=code.as_str(), message~)
  }
  (
    json_obj([("applied", Json(applied)), ("digest", Json(wb.state_digest()))]),
    [],
  )
}

///|
fn ReplicaSession::handle_xlsx_set_formula(
  self : ReplicaSession,
  fields : Map[String, Json],
) -> (Json, Array[Bytes]) raise ReplicaError {
  let wb = self.require_xlsx()
  let sheet_id = req_str(fields, "sheetId")
  let cell = req_str(fields, "cell")
  let formula = req_str(fields, "formula")
  let author_id = opt_str(fields, "authorId", self.actor_id)
  let op = wb.capture_formula_write_a1(sheet_id, cell, formula, author_id~) catch {
    @xlsx.XlsxCollabError(code~, message~) =>
      raise ReplicaError(code=code.as_str(), message~)
  }
  let applied = wb.apply_cell_write_op(op) catch {
    @xlsx.XlsxCollabError(code~, message~) =>
      raise ReplicaError(code=code.as_str(), message~)
  }
  (
    json_obj([("applied", Json(applied)), ("digest", Json(wb.state_digest()))]),
    [],
  )
}

///|
fn ReplicaSession::handle_xlsx_eval_cell(
  self : ReplicaSession,
  fields : Map[String, Json],
) -> (Json, Array[Bytes]) raise ReplicaError {
  let wb = self.require_xlsx()
  let sheet_id = req_str(fields, "sheetId")
  let cell = req_str(fields, "cell")
  let val = wb.eval_a1(sheet_id, cell)
  let res = match val {
    Empty => json_obj([("kind", Json("empty")), ("value", Json::null())])
    Num(n) => json_obj([("kind", Json("number")), ("value", Json(n))])
    Text(s) => json_obj([("kind", Json("text")), ("value", Json(s))])
    Bool(b) => json_obj([("kind", Json("bool")), ("value", Json(b))])
    Err(e) => json_obj([("kind", Json("error")), ("value", Json(e))])
  }
  (res, [])
}

///|
fn ReplicaSession::handle_xlsx_formula(
  self : ReplicaSession,
  fields : Map[String, Json],
) -> (Json, Array[Bytes]) raise ReplicaError {
  let wb = self.require_xlsx()
  let sheet_id = req_str(fields, "sheetId")
  let cell = req_str(fields, "cell")
  let f = match wb.formula_a1(sheet_id, cell) {
    Some(s) => Json(s)
    None => Json::null()
  }
  (json_obj([("formula", f)]), [])
}

///|
fn ReplicaSession::handle_xlsx_digest(
  self : ReplicaSession,
) -> (Json, Array[Bytes]) raise ReplicaError {
  let wb = self.require_xlsx()
  let conflicts = wb.blocking_conflicts()
  (
    json_obj([
      ("digest", Json(wb.state_digest())),
      ("hasBlockingConflicts", Json(!conflicts.is_empty())),
      ("blockingConflictCount", Json(conflicts.length().to_double())),
    ]),
    [],
  )
}

///|
fn ReplicaSession::handle_docx_insert_text(
  self : ReplicaSession,
  fields : Map[String, Json],
) -> (Json, Array[Bytes]) raise ReplicaError {
  let doc = self.require_docx()
  let story_id = opt_str(fields, "storyId", "main")
  let offset = req_int(fields, "utf16Offset")
  let text = req_str(fields, "text")
  let ids = doc.insert_text(story_id, offset, text) catch {
    @docx.DocxError(code~, message~) =>
      raise ReplicaError(code=code.as_str(), message~)
  }
  let out_ids : Array[Json] = []
  for id in ids {
    out_ids.push(Json(id))
  }
  (json_obj([("itemIds", Json(out_ids))]), [])
}

///|
fn ReplicaSession::handle_docx_delete_text(
  self : ReplicaSession,
  fields : Map[String, Json],
) -> (Json, Array[Bytes]) raise ReplicaError {
  let doc = self.require_docx()
  let story_id = opt_str(fields, "storyId", "main")
  let offset = req_int(fields, "utf16Offset")
  let length = req_int(fields, "length")
  doc.delete_text(story_id, offset, length) catch {
    @docx.DocxError(code~, message~) =>
      raise ReplicaError(code=code.as_str(), message~)
  }
  (json_obj([("ok", Json(true))]), [])
}

///|
fn ReplicaSession::handle_docx_split_para(
  self : ReplicaSession,
  fields : Map[String, Json],
) -> (Json, Array[Bytes]) raise ReplicaError {
  let doc = self.require_docx()
  let story_id = opt_str(fields, "storyId", "main")
  let para_id = req_str(fields, "paraId")
  let offset = req_int(fields, "utf16Offset")
  let new_para_id = req_str(fields, "newParaId")
  doc.split_paragraph(story_id, para_id, offset, new_para_id) catch {
    @docx.DocxError(code~, message~) =>
      raise ReplicaError(code=code.as_str(), message~)
  }
  (json_obj([("newParaId", Json(new_para_id))]), [])
}

///|
fn ReplicaSession::handle_docx_create_comment(
  self : ReplicaSession,
  fields : Map[String, Json],
) -> (Json, Array[Bytes]) raise ReplicaError {
  let doc = self.require_docx()
  let thread_id = req_str(fields, "threadId")
  let story_id = opt_str(fields, "storyId", "main")
  let start_utf16 = req_int(fields, "startUtf16")
  let end_utf16 = req_int(fields, "endUtf16")
  let body = req_str(fields, "body")
  let c = doc.create_comment(thread_id, story_id, start_utf16, end_utf16, body) catch {
    @docx.DocxError(code~, message~) =>
      raise ReplicaError(code=code.as_str(), message~)
  }
  (json_obj([("threadId", Json(c.thread_id)), ("body", Json(c.body))]), [])
}

///|
fn ReplicaSession::handle_docx_reply_comment(
  self : ReplicaSession,
  fields : Map[String, Json],
) -> (Json, Array[Bytes]) raise ReplicaError {
  let doc = self.require_docx()
  let thread_id = req_str(fields, "threadId")
  let reply_id = req_str(fields, "replyId")
  let text = req_str(fields, "text")
  let r = doc.reply_comment(thread_id, reply_id, text) catch {
    @docx.DocxError(code~, message~) =>
      raise ReplicaError(code=code.as_str(), message~)
  }
  (json_obj([("replyId", Json(r.reply_id)), ("text", Json(r.text))]), [])
}

///|
fn ReplicaSession::handle_docx_text(
  self : ReplicaSession,
  fields : Map[String, Json],
) -> (Json, Array[Bytes]) raise ReplicaError {
  let doc = self.require_docx()
  let story_id = opt_str(fields, "storyId", "main")
  let text = doc.story_plain_text(story_id) catch {
    @docx.DocxError(code~, message~) =>
      raise ReplicaError(code=code.as_str(), message~)
  }
  (json_obj([("text", Json(text))]), [])
}

///|
fn ReplicaSession::handle_docx_encode_sv(
  self : ReplicaSession,
) -> (Json, Array[Bytes]) raise ReplicaError {
  let doc = self.require_docx()
  let sv = doc.encode_yrs_state_vector()
  (
    json_obj([
      ("byteLength", Json(sv.length().to_double())),
      ("outputCount", Json(1)),
    ]),
    [sv],
  )
}

///|
fn ReplicaSession::handle_docx_encode_diff(
  self : ReplicaSession,
  fields : Map[String, Json],
  inputs : Array[Bytes],
) -> (Json, Array[Bytes]) raise ReplicaError {
  let doc = self.require_docx()
  let sv = match fields.get("svSlot") {
    None | Some(Null) => b""
    Some(_) => read_slot(inputs, req_int(fields, "svSlot"))
  }
  let diff = doc.encode_yrs_diff(sv) catch {
    @docx.DocxError(code~, message~) =>
      raise ReplicaError(code=code.as_str(), message~)
  }
  (
    json_obj([
      ("byteLength", Json(diff.length().to_double())),
      ("outputCount", Json(1)),
    ]),
    [diff],
  )
}

///|
fn ReplicaSession::handle_docx_digest(
  self : ReplicaSession,
  fields : Map[String, Json],
) -> (Json, Array[Bytes]) raise ReplicaError {
  let doc = self.require_docx()
  let story_id = opt_str(fields, "storyId", "main")
  let snap = doc.normalized_snapshot() catch {
    @docx.DocxError(code~, message~) =>
      raise ReplicaError(code=code.as_str(), message~)
  }
  let text = doc.story_plain_text(story_id) catch {
    @docx.DocxError(code~, message~) =>
      raise ReplicaError(code=code.as_str(), message~)
  }
  (
    json_obj([
      ("canSave", Json(snap.can_save)),
      ("blockingConflicts", Json(snap.blocking_conflicts.to_double())),
      ("text", Json(text)),
    ]),
    [],
  )
}

///|
fn parse_pptx_kind(s : String) -> @pptx_pdf.PptxNodeKind raise ReplicaError {
  match s.to_lower() {
    "slide" => Slide
    "group" => Group
    "shape" => Shape
    "connector" => Connector
    "textbox" => TextBox
    "tablecell" => TableCell
    "image" => Image
    _ =>
      raise ReplicaError(
        code="invalid-operation",
        message="Unknown pptx node kind: \{s}",
      )
  }
}

///|
fn parse_pptx_preds(
  fields : Map[String, Json],
  engine : @pptx_pdf.PptxCollabEngine,
) -> Array[@crdt.OpId] raise ReplicaError {
  match fields.get("preds") {
    None | Some(Null) => {
      let has_child : Map[String, Bool] = Map([])
      for _, op in engine.accepted {
        for p in op.preds {
          has_child[p.key()] = true
        }
      }
      let tips : Array[@crdt.OpId] = []
      for k in engine.op_order() {
        if !has_child.contains(k) && engine.accepted.get(k) is Some(op) {
          tips.push(op.id)
        }
      }
      tips
    }
    Some(Array(items)) => {
      let out : Array[@crdt.OpId] = []
      for item in items {
        let obj = get_fields(item)
        guard obj.get("counter") is Some(cv) && !(cv is Null) else {
          raise ReplicaError(
            code="invalid-operation",
            message="Missing preds[].counter",
          )
        }
        let step_u64 = opt_u64(obj, "step", 0UL)
        guard step_u64 <= 4_294_967_295UL else {
          raise ReplicaError(
            code="invalid-operation",
            message="Invalid preds[].step",
          )
        }
        out.push({
          replica_id: req_str(obj, "replicaId"),
          counter: opt_u64(obj, "counter", 0UL),
          step: step_u64.to_uint(),
        })
      }
      out
    }
    _ =>
      raise ReplicaError(
        code="invalid-operation",
        message="Invalid preds array",
      )
  }
}

///|
fn pptx_submit_response(
  engine : @pptx_pdf.PptxCollabEngine,
  op : @pptx_pdf.PptxLogOp,
) -> (Json, Array[Bytes]) raise ReplicaError {
  let res = engine.submit_op(op) catch {
    @pptx_pdf.PptxPdfError(code~, message~) =>
      raise ReplicaError(code=code.as_str(), message~)
  }
  (
    json_obj([
      ("integratedCount", Json(res.integrated.length().to_double())),
      ("conflictCount", Json(res.new_conflicts.length().to_double())),
      ("digest", Json(engine.canonical_state_digest())),
    ]),
    [],
  )
}

///|
fn ReplicaSession::handle_pptx_create_node(
  self : ReplicaSession,
  fields : Map[String, Json],
) -> (Json, Array[Bytes]) raise ReplicaError {
  let engine = self.require_pptx()
  let (op_id, lamport) = self.next_op_ids(fields)
  let before_id = if fields.get("beforeId") is Some(String(s)) {
    Some(s)
  } else {
    None
  }
  let op : @pptx_pdf.PptxLogOp = {
    id: op_id,
    lamport,
    preds: parse_pptx_preds(fields, engine),
    author_id: opt_str(fields, "authorId", self.actor_id),
    kind: CreateNode(
      node_id=req_str(fields, "nodeId"),
      kind=parse_pptx_kind(req_str(fields, "kind")),
      parent_id=opt_str(fields, "parentId", "root"),
      before_id~,
      transform=@pptx_pdf.Affine2D::identity(),
      fill=opt_str(fields, "fill", ""),
      rel_id=opt_str(fields, "relId", ""),
      asset_sha256=opt_str(fields, "assetSha256", ""),
      connector_start=opt_str(fields, "connectorStart", ""),
      connector_end=opt_str(fields, "connectorEnd", ""),
      master_ref=opt_str(fields, "masterRef", ""),
      layout_ref=opt_str(fields, "layoutRef", ""),
    ),
    batch_id: opt_str(fields, "batchId", "b1"),
  }
  pptx_submit_response(engine, op)
}

///|
fn ReplicaSession::handle_pptx_move_node(
  self : ReplicaSession,
  fields : Map[String, Json],
) -> (Json, Array[Bytes]) raise ReplicaError {
  let engine = self.require_pptx()
  let (op_id, lamport) = self.next_op_ids(fields)
  let before_id = if fields.get("beforeId") is Some(String(s)) {
    Some(s)
  } else {
    None
  }
  let op : @pptx_pdf.PptxLogOp = {
    id: op_id,
    lamport,
    preds: parse_pptx_preds(fields, engine),
    author_id: opt_str(fields, "authorId", self.actor_id),
    kind: MoveNode({
      op_id,
      node_id: req_str(fields, "nodeId"),
      parent_id: req_str(fields, "parentId"),
      before_id,
      transform: @pptx_pdf.Affine2D::identity(),
      parent_revision: opt_str(fields, "parentRevision", ""),
      expected_parent_world: None,
    }),
    batch_id: opt_str(fields, "batchId", "b1"),
  }
  pptx_submit_response(engine, op)
}

///|
fn ReplicaSession::handle_pptx_delete_node(
  self : ReplicaSession,
  fields : Map[String, Json],
) -> (Json, Array[Bytes]) raise ReplicaError {
  let engine = self.require_pptx()
  let (op_id, lamport) = self.next_op_ids(fields)
  let op : @pptx_pdf.PptxLogOp = {
    id: op_id,
    lamport,
    preds: parse_pptx_preds(fields, engine),
    author_id: opt_str(fields, "authorId", self.actor_id),
    kind: DeleteNode(node_id=req_str(fields, "nodeId")),
    batch_id: opt_str(fields, "batchId", "b1"),
  }
  pptx_submit_response(engine, op)
}

///|
fn ReplicaSession::handle_pptx_slide_order(
  self : ReplicaSession,
) -> (Json, Array[Bytes]) raise ReplicaError {
  let engine = self.require_pptx()
  let out : Array[Json] = []
  for s in engine.slide_order() {
    out.push(Json(s))
  }
  (json_obj([("slides", Json(out))]), [])
}

///|
fn ReplicaSession::handle_pptx_digest(
  self : ReplicaSession,
) -> (Json, Array[Bytes]) raise ReplicaError {
  let engine = self.require_pptx()
  let order : Array[Json] = []
  for k in engine.op_order() {
    order.push(Json(k))
  }
  (
    json_obj([
      ("digest", Json(engine.canonical_state_digest())),
      ("conflictCount", Json(engine.conflicts().length().to_double())),
      ("opOrder", Json(order)),
    ]),
    [],
  )
}

///|
fn parse_pdf_write_kind(
  s : String,
) -> @pptx_pdf.PdfWriteKind raise ReplicaError {
  match s.to_lower() {
    "annotation" => Annotation
    "formfield" | "form-field" => FormField
    "bodytext" | "body-text" => BodyText
    "pageswap" | "page-swap" => PageSwap
    "pagerotate" | "page-rotate" => PageRotate
    "certificatesign" | "certificate-sign" => CertificateSign
    "permanentredaction" | "permanent-redaction" => PermanentRedaction
    "scriptaction" | "script-action" => ScriptAction
    _ =>
      raise ReplicaError(
        code="invalid-operation",
        message="Unknown pdf write kind: \{s}",
      )
  }
}

///|
fn ReplicaSession::handle_pdf_add_highlight(
  self : ReplicaSession,
  fields : Map[String, Json],
) -> (Json, Array[Bytes]) raise ReplicaError {
  let engine = self.require_pdf()
  let (op_id, lamport) = self.next_op_ids(fields)
  let quads : Array[Double] = []
  match fields.get("quadPoints") {
    Some(Array(arr)) =>
      for item in arr {
        match item {
          Number(v, ..) => quads.push(v)
          _ =>
            raise ReplicaError(
              code="invalid-operation",
              message="quadPoints must be numbers",
            )
        }
      }
    _ =>
      raise ReplicaError(
        code="invalid-operation",
        message="Missing quadPoints array",
      )
  }
  let op : @pptx_pdf.PdfLogOp = {
    id: op_id,
    lamport,
    preds: [],
    generation: self.generation,
    author_id: opt_str(fields, "authorId", self.actor_id),
    kind: AddHighlight(
      target={
        generation: self.generation,
        page_id: opt_str(fields, "pageId", "p1"),
        annotation_id: req_str(fields, "annotationId"),
        quad_points: quads,
      },
      text_anchor=opt_str(fields, "textAnchor", ""),
      color=opt_str(fields, "color", "#ffeb3b"),
      from_viewport=fields.get("fromViewport") is Some(True),
    ),
  }
  let applied = engine.submit_op(op) catch {
    @pptx_pdf.PptxPdfError(code~, message~) =>
      raise ReplicaError(code=code.as_str(), message~)
  }
  (
    json_obj([
      ("applied", Json(applied)),
      ("digest", Json(engine.canonical_state_digest())),
    ]),
    [],
  )
}

///|
fn ReplicaSession::handle_pdf_set_form_field(
  self : ReplicaSession,
  fields : Map[String, Json],
) -> (Json, Array[Bytes]) raise ReplicaError {
  let engine = self.require_pdf()
  let (op_id, lamport) = self.next_op_ids(fields)
  let value : @pptx_pdf.PdfFormValue = match fields.get("value") {
    Some(True) => BoolValue(true)
    Some(False) => BoolValue(false)
    Some(String(s)) =>
      if opt_str(fields, "kind", "text") == "choice" {
        ChoiceValue(s)
      } else {
        TextValue(s)
      }
    _ =>
      raise ReplicaError(
        code="invalid-operation",
        message="Invalid pdf form field value",
      )
  }
  let op : @pptx_pdf.PdfLogOp = {
    id: op_id,
    lamport,
    preds: [],
    generation: self.generation,
    author_id: opt_str(fields, "authorId", self.actor_id),
    kind: SetFormField(
      field_id=req_str(fields, "fieldId"),
      value~,
      appearance=opt_str(fields, "appearance", ""),
      action_script=opt_str(fields, "actionScript", ""),
    ),
  }
  let applied = engine.submit_op(op) catch {
    @pptx_pdf.PptxPdfError(code~, message~) =>
      raise ReplicaError(code=code.as_str(), message~)
  }
  (
    json_obj([
      ("applied", Json(applied)),
      ("digest", Json(engine.canonical_state_digest())),
    ]),
    [],
  )
}

///|
fn ReplicaSession::handle_pdf_check_write_allowed(
  self : ReplicaSession,
  fields : Map[String, Json],
) -> (Json, Array[Bytes]) raise ReplicaError {
  let engine = self.require_pdf()
  let wk = parse_pdf_write_kind(req_str(fields, "writeKind"))
  engine.check_write_allowed(wk) catch {
    @pptx_pdf.PptxPdfError(code~, message~) =>
      raise ReplicaError(code=code.as_str(), message~)
  }
  (json_obj([("allowed", Json(true))]), [])
}

///|
fn ReplicaSession::handle_pdf_export_status(
  self : ReplicaSession,
) -> (Json, Array[Bytes]) raise ReplicaError {
  let engine = self.require_pdf()
  let st = engine.export_status()
  (
    json_obj([
      ("generation", Json(st.generation)),
      ("canExportLossless", Json(st.can_export_lossless)),
      ("canSaveAuthoritative", Json(st.can_save_authoritative)),
      ("hasBlockingConflicts", Json(st.has_blocking_conflicts)),
      ("historyStripped", Json(st.history_stripped)),
      ("signedLocked", Json(st.signed_locked)),
      ("digest", Json(engine.canonical_state_digest())),
    ]),
    [],
  )
}
