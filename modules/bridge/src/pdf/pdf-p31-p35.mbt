///|
const MaxPdfTemplates : Int32 = 8

///|
const MaxPdfGeometryItems : Int32 = 65536

///|
const MaxPdfBatchAttachments : Int32 = 16

///|
const PdfPi : Double = 3.14159265358979323846

///|
priv struct PdfTemplateEntry {
  id : String
  plan : @model.PdfTemplatePlan
}

///|
fn Context::store_template(
  self : Context,
  plan : @model.PdfTemplatePlan,
) -> String {
  let id = "tpl-" + self.next_template_id.to_string()
  self.next_template_id += 1
  if self.templates.length() >= MaxPdfTemplates {
    ignore(self.templates.remove(0))
  }
  self.templates.push({ id, plan, })
  id
}

///|
fn Context::find_template(
  self : Context,
  id : String,
) -> @model.PdfTemplatePlan raise @failure.Failure {
  for entry in self.templates {
    if entry.id == id {
      return entry.plan
    }
  }
  @failure.reject(
    "stale-template",
    "Compiled PDF template expired or does not exist; compile again",
    part="templateId",
  )
}

///|
fn pdf_sin_cos(degrees : Double) -> (Double, Double) {
  let mut norm = degrees % 360.0
  if norm > 180.0 {
    norm -= 360.0
  } else if norm < -180.0 {
    norm += 360.0
  }
  if norm == 0.0 || norm == 180.0 || norm == -180.0 {
    return (0.0, if norm == 0.0 { 1.0 } else { -1.0 })
  }
  if norm == 90.0 {
    return (1.0, 0.0)
  }
  if norm == -90.0 {
    return (-1.0, 0.0)
  }
  let rad = norm * PdfPi / 180.0
  // Fold into [-pi/2, pi/2] so the 10-term Taylor series converges to < 1e-16.
  let (x, cos_sign) = if rad > PdfPi / 2.0 {
    (PdfPi - rad, -1.0)
  } else if rad < -PdfPi / 2.0 {
    (-PdfPi - rad, -1.0)
  } else {
    (rad, 1.0)
  }
  let x2 = x * x
  let mut sin_term = x
  let mut sin_sum = x
  let mut cos_term = 1.0
  let mut cos_sum = 1.0
  for n in 1..<11 {
    let k = (n * 2).to_double()
    cos_term = -cos_term * x2 / ((k - 1.0) * k)
    cos_sum += cos_term
    sin_term = -sin_term * x2 / (k * (k + 1.0))
    sin_sum += sin_term
  }
  (sin_sum, cos_sign * cos_sum)
}

///|
/// Builds the 2D affine rotation matrix around `(x, y)` matching PDF placement rotation.
fn pdf_placement_transform(placement : @model.PdfPlacement) -> Array[Double] {
  if placement.rotation == 0.0 ||
    placement.rotation.is_nan() ||
    placement.rotation.is_inf() {
    return [1.0, 0.0, 0.0, 1.0, 0.0, 0.0]
  }
  let (s, c) = pdf_sin_cos(placement.rotation)
  let px = placement.x
  let py = placement.y
  [c, s, -s, c, px - px * c + py * s, py - px * s - py * c]
}

///|
fn is_fatal_geometry_error(code : String) -> Bool {
  code == "source-range-required" ||
  code == "pdf-work-pending" ||
  code == "limit-exceeded" ||
  code == "closed-session" ||
  code == "stale-revision" ||
  code == "invalid-page"
}

///|
fn json_string_field(
  obj : Map[String, Json],
  key : String,
) -> String raise @failure.Failure {
  guard obj.get(key) is Some(String(value)) else {
    @failure.reject("invalid-pdf", "Expected string field '\{key}'")
  }
  value
}

///|
fn json_number_field(
  obj : Map[String, Json],
  key : String,
) -> Double raise @failure.Failure {
  guard obj.get(key) is Some(Number(value, ..)) &&
    !value.is_nan() &&
    !value.is_inf() else {
    @failure.reject("invalid-pdf", "Expected finite numeric field '\{key}'")
  }
  value
}

///|
fn json_optional_int_field(
  obj : Map[String, Json],
  key : String,
  default : Int32,
) -> Int32 {
  match obj.get(key) {
    Some(Number(value, ..)) if !value.is_nan() && !value.is_inf() =>
      value.to_int()
    _ => default
  }
}

///|
fn json_matrix_field(obj : Map[String, Json], key : String) -> @layout.Matrix {
  match obj.get(key) {
    Some(Object(m)) =>
      match
        (m.get("a"), m.get("b"), m.get("c"), m.get("d"), m.get("e"), m.get("f")) {
        (
          Some(Number(a, ..)),
          Some(Number(b, ..)),
          Some(Number(c, ..)),
          Some(Number(d, ..)),
          Some(Number(e, ..)),
          Some(Number(f, ..)),
        ) => { a, b, c, d, e, f, }
        _ => @layout.Matrix::identity()
      }
    _ => @layout.Matrix::identity()
  }
}

///|
fn json_placement_field(obj : Map[String, Json]) -> @model.PdfPlacement? {
  match
    (
      obj.get("x"),
      obj.get("y"),
      obj.get("width"),
      obj.get("height"),
      obj.get("rotation"),
    ) {
    (
      Some(Number(x, ..)),
      Some(Number(y, ..)),
      Some(Number(width, ..)),
      Some(Number(height, ..)),
      rot,
    ) if !x.is_nan() &&
      !x.is_inf() &&
      !y.is_nan() &&
      !y.is_inf() &&
      !width.is_nan() &&
      !width.is_inf() &&
      !height.is_nan() &&
      !height.is_inf() => {
      let rotation = match rot {
        Some(Number(r, ..)) if !r.is_nan() && !r.is_inf() => r
        _ => 0.0
      }
      Some({ x, y, width, height, rotation, })
    }
    _ => None
  }
}

///|
fn quad_display_rect(
  value : Json?,
  display_matrix : @layout.Matrix,
) -> (Double, Double, Double, Double)? {
  guard value is Some(Array(items)) else { return None }
  let coords : Array[Double] = []
  for item in items {
    guard item is Number(num, ..) && !num.is_nan() && !num.is_inf() else {
      return None
    }
    coords.push(num)
  }
  let points : Array[(Double, Double)] = if coords.length() == 8 {
    [
      display_matrix.point(coords[0], coords[1]),
      display_matrix.point(coords[2], coords[3]),
      display_matrix.point(coords[4], coords[5]),
      display_matrix.point(coords[6], coords[7]),
    ]
  } else if coords.length() == 4 {
    [
      display_matrix.point(coords[0], coords[1]),
      display_matrix.point(coords[2], coords[1]),
      display_matrix.point(coords[2], coords[3]),
      display_matrix.point(coords[0], coords[3]),
    ]
  } else {
    return None
  }
  let mut min_x = points[0].0
  let mut max_x = points[0].0
  let mut min_y = points[0].1
  let mut max_y = points[0].1
  for i in 1..<points.length() {
    let (px, py) = points[i]
    if px < min_x {
      min_x = px
    }
    if px > max_x {
      max_x = px
    }
    if py < min_y {
      min_y = py
    }
    if py > max_y {
      max_y = py
    }
  }
  Some((min_x, min_y, (max_x - min_x).max(0.0), (max_y - min_y).max(0.0)))
}

///|
fn push_geometry_object(
  objects : Array[Json],
  id : String,
  kind : String,
  placement : @model.PdfPlacement,
  read_only : Bool,
) -> Unit raise @failure.Failure {
  guard objects.length() < MaxPdfGeometryItems else {
    @failure.reject(
      "limit-exceeded", "Page geometry objects exceed 65536 budget",
    )
  }
  let entry : Json = {
    "id": id,
    "kind": kind,
    "x": placement.x,
    "y": placement.y,
    "width": placement.width,
    "height": placement.height,
    "transform": pdf_placement_transform(placement),
    "zIndex": objects.length(),
    "readOnly": read_only,
  }
  objects.push(entry)
}

///|
fn quad_display_points(
  value : Json?,
  display_matrix : @layout.Matrix,
) -> ((Double, Double), (Double, Double), (Double, Double), (Double, Double))? {
  guard value is Some(Array(items)) && items.length() == 8 else { return None }
  let coords : Array[Double] = []
  for item in items {
    guard item is Number(num, ..) && !num.is_nan() && !num.is_inf() else {
      return None
    }
    coords.push(num)
  }
  Some(
    (
      display_matrix.point(coords[0], coords[1]),
      display_matrix.point(coords[2], coords[3]),
      display_matrix.point(coords[4], coords[5]),
      display_matrix.point(coords[6], coords[7]),
    ),
  )
}

///|
fn collect_pdf_geometry_lines(
  session : @model.PdfSession,
  page_1based : Int32,
) -> Array[Json] raise @failure.Failure {
  let lines : Array[Json] = []
  let mut caret_total : Int32 = 0
  let mut block_base : Int32 = 0
  let mut start_index : Int32 = 0
  while true {
    let batch : Json? = Some(
      session.extract_blocks_page(
        page_1based,
        include_hidden=false,
        start_index~,
        limit=1024,
        max_bytes=1048576,
      ),
    ) catch {
      @failure.Failure(code~, ..) as err => {
        if is_fatal_geometry_error(code) {
          raise err
        }
        None
      }
    }
    guard batch is Some(Object(batch_obj)) else { break }
    let display_matrix = json_matrix_field(batch_obj, "displayMatrix")
    if batch_obj.get("blocks") is Some(Array(blocks)) {
      for b_idx, block in blocks {
        guard block is Object(block_obj) &&
          block_obj.get("lines") is Some(Array(block_lines)) else {
          continue
        }
        for l_idx, line in block_lines {
          guard line is Object(line_obj) else { continue }
          guard quad_display_rect(line_obj.get("quad"), display_matrix)
            is Some((lx, ly, lw, lh)) else {
            continue
          }
          guard lines.length() < MaxPdfGeometryItems else {
            @failure.reject(
              "limit-exceeded", "Page geometry lines exceed 65536 budget",
            )
          }
          let line_pts = quad_display_points(
            line_obj.get("quad"),
            display_matrix,
          )
          let mut is_vertical = match line_pts {
            Some(((p0x, p0y), (p1x, p1y), _, _)) =>
              (p1x - p0x).abs() > (p1y - p0y).abs()
            None => false
          }
          let carets : Array[Json] = []
          if line_obj.get("glyphs") is Some(Array(glyphs)) {
            let mut saw_glyph_orient = false
            for glyph in glyphs {
              guard glyph is Object(g_obj) else { continue }
              guard quad_display_points(g_obj.get("quad"), display_matrix)
                is Some(((p0x, p0y), (p1x, p1y), (p2x, p2y), (p3x, p3y))) else {
                continue
              }
              if !saw_glyph_orient && line_pts is None {
                is_vertical = (p1x - p0x).abs() > (p1y - p0y).abs()
                saw_glyph_orient = true
              }
              let start_u16 = json_optional_int_field(g_obj, "startUtf16", 0)
              let end_u16 = json_optional_int_field(
                g_obj, "endUtf16", start_u16,
              )
              let disp_start = json_optional_int_field(
                g_obj, "displayStartUtf16", start_u16,
              )
              let disp_end = json_optional_int_field(
                g_obj, "displayEndUtf16", end_u16,
              )
              guard caret_total + 2 <= MaxPdfGeometryItems else {
                @failure.reject(
                  "limit-exceeded", "Page geometry carets exceed 65536 budget",
                )
              }
              caret_total += 2
              if is_vertical {
                carets.push({
                  "offset": disp_start,
                  "x": p0x.min(p1x),
                  "y": (p0y + p1y) / 2.0,
                  "height": (p1x - p0x).abs(),
                  "affinity": "after",
                  "bidiLevel": 0,
                  "frameStart": Json::null(),
                })
                carets.push({
                  "offset": disp_end,
                  "x": p2x.min(p3x),
                  "y": (p2y + p3y) / 2.0,
                  "height": (p2x - p3x).abs(),
                  "affinity": "before",
                  "bidiLevel": 0,
                  "frameStart": Json::null(),
                })
              } else {
                carets.push({
                  "offset": disp_start,
                  "x": (p0x + p1x) / 2.0,
                  "y": p0y.min(p1y),
                  "height": (p1y - p0y).abs(),
                  "affinity": "after",
                  "bidiLevel": 0,
                  "frameStart": Json::null(),
                })
                carets.push({
                  "offset": disp_end,
                  "x": (p2x + p3x) / 2.0,
                  "y": p2y.min(p3y),
                  "height": (p2y - p3y).abs(),
                  "affinity": "before",
                  "bidiLevel": 0,
                  "frameStart": Json::null(),
                })
              }
            }
          }
          let vertical_json : Json = if is_vertical {
            Json::array([
              Json(0.0),
              Json(1.0),
              Json(1.0),
              Json(0.0),
              Json(0.0),
              Json(0.0),
            ])
          } else {
            Json::null()
          }
          let line_json : Json = {
            "paragraph": block_base + b_idx,
            "lineIndex": l_idx,
            "x": lx,
            "y": ly,
            "width": lw,
            "height": lh,
            "vertical": vertical_json,
            "baseLevel": 0,
            "cellClip": Json::null(),
            "readOnlyReason": session.readOnlyReason,
            "carets": carets,
          }
          lines.push(line_json)
        }
      }
      block_base += blocks.length()
    }
    let has_more = batch_obj.get("hasMore") is Some(True)
    if !has_more {
      break
    }
    match batch_obj.get("nextIndex") {
      Some(Number(next_val, ..)) => {
        let next_idx = next_val.to_int()
        if next_idx <= start_index {
          break
        }
        start_index = next_idx
      }
      _ => break
    }
  }
  lines
}

///|
fn pdf_page_geometry_index(
  context : Context,
  session : @model.PdfSession,
  input : Json,
) -> String raise @failure.Failure {
  let command : @proto.PdfPageGeometryIndexRequest = @common.request(input)
  let revision = command.revision.value
  let current_revision = session.current_revision()
  guard revision == current_revision else {
    @failure.reject("stale-revision", "PDF revision changed")
  }
  let query_json = session.query()
  guard query_json is Object(query_obj) &&
    query_obj.get("pages") is Some(Array(pages_arr)) else {
    @failure.reject("invalid-pdf", "Invalid PDF query state")
  }
  let page_1based = command.page.value
  guard page_1based >= 1 && page_1based <= pages_arr.length() else {
    @failure.reject(
      "invalid-page",
      "PDF page index \{page_1based} is out of range 1..\{pages_arr.length()}",
    )
  }
  guard pages_arr[page_1based - 1] is Object(page_obj) else {
    @failure.reject("invalid-pdf", "Invalid PDF page summary")
  }
  let page_id = json_string_field(page_obj, "id")
  let page_width = json_number_field(page_obj, "width")
  let page_height = json_number_field(page_obj, "height")
  let layout_id = match command.layoutId {
    Some(id) => {
      let hit = session.hit(id.value, 0.0, 0.0)
      guard hit.page == page_id else {
        @failure.reject(
          "stale-layout", "PDF layoutId does not match requested page",
        )
      }
      id.value
    }
    None => 0
  }
  let doc_read_only = !session.readOnlyReason.is_empty()
  let objects : Array[Json] = []
  let page_objects : Array[@model.PdfObjectEntry] = session.objects(
      revision,
      page_id,
      context.probe,
      Map([]),
    ).objects catch {
      @failure.Failure(code~, ..) as err => {
        if is_fatal_geometry_error(code) {
          raise err
        }
        []
      }
    }
  for obj in page_objects {
    if !obj.foreground {
      push_geometry_object(
        objects,
        obj.id,
        obj.kind,
        obj.placement,
        doc_read_only || !obj.readOnlyReason.is_empty(),
      )
    }
  }
  if query_obj.get("annotations") is Some(Array(annotations)) {
    for annot in annotations {
      guard annot is Object(a_obj) &&
        a_obj.get("page") is Some(String(p)) &&
        p == page_id else {
        continue
      }
      let annot_id = json_string_field(a_obj, "id")
      let annot_kind = match a_obj.get("kind") {
        Some(String(k)) => k
        _ => "Unknown"
      }
      let annot_ro = match a_obj.get("readOnlyReason") {
        Some(String(r)) => !r.is_empty()
        _ => false
      }
      let detail : @model.PdfAnnotationDetails? = Some(
        session.annotation_details(revision, page_id, annot_id),
      ) catch {
        @failure.Failure(code~, ..) as err => {
          if is_fatal_geometry_error(code) {
            raise err
          }
          None
        }
      }
      let (placement, read_only) = match detail {
        Some(d) => (d.style.placement, doc_read_only || annot_ro)
        None =>
          ({ x: 0.0, y: 0.0, width: 0.0, height: 0.0, rotation: 0.0, }, true)
      }
      push_geometry_object(
        objects,
        annot_id,
        "annotation:" + annot_kind,
        placement,
        read_only,
      )
    }
  }
  if query_obj.get("fields") is Some(Array(fields)) {
    for field in fields {
      guard field is Object(f_obj) else { continue }
      let field_id = json_string_field(f_obj, "id")
      let field_kind = match f_obj.get("kind") {
        Some(String(k)) => k
        _ => "field"
      }
      let field_ro = match f_obj.get("readOnlyReason") {
        Some(String(r)) => !r.is_empty()
        _ => false
      }
      guard f_obj.get("widgets") is Some(Array(widgets)) else { continue }
      for widget in widgets {
        guard widget is Object(w_obj) &&
          w_obj.get("page") is Some(String(p)) &&
          p == page_id &&
          w_obj.get("placement") is Some(Object(placement_obj)) else {
          continue
        }
        guard json_placement_field(placement_obj) is Some(placement) else {
          continue
        }
        let widget_id = match w_obj.get("id") {
          Some(String(wid)) => wid
          _ => "0"
        }
        push_geometry_object(
          objects,
          "widget:" + field_id + ":" + widget_id,
          "form:" + field_kind,
          placement,
          doc_read_only || field_ro,
        )
      }
    }
  }
  for obj in page_objects {
    if obj.foreground {
      push_geometry_object(
        objects,
        obj.id,
        obj.kind,
        obj.placement,
        doc_read_only || !obj.readOnlyReason.is_empty(),
      )
    }
  }
  let lines = collect_pdf_geometry_lines(session, page_1based)
  let result : Json = {
    "revision": revision,
    "layoutId": layout_id,
    "page": page_1based,
    "width": page_width,
    "height": page_height,
    "objects": objects,
    "lines": lines,
    "tables": ([] : Array[Json]),
  }
  result.stringify()
}

///|
fn check_missing_policy(raw : String?) -> String? raise @failure.Failure {
  match raw {
    None => None
    Some("error") => Some("error")
    Some("empty") => Some("empty")
    Some(_) =>
      @failure.reject(
        "invalid-operation",
        "Template missing policy must be 'error' or 'empty'",
        part="missing",
      )
  }
}

///|
fn pdf_compile_template(
  context : Context,
  session : @model.PdfSession,
  input : Json,
) -> String raise @failure.Failure {
  let command : @proto.CompilePdfTemplateRequest = @common.request(input)
  let revision = command.revision.value
  let current_revision = session.current_revision()
  guard revision == current_revision else {
    @failure.reject("stale-revision", "PDF revision changed")
  }
  let missing_mode = check_missing_policy(command.missing)
  let lim = command.limits
  let plan = session.compile_template_opts(
    missing?=missing_mode,
    max_depth?=lim.bind(l => l.maxDepth.map(v => v.value)),
    max_expanded_units?=lim.bind(l => l.maxExpandedUnits.map(v => v.value)),
    max_decoded_image_bytes?=lim.bind(l => {
      l.maxDecodedImageBytes.map(v => v.value)
    }),
    max_output_bytes?=lim.bind(l => l.maxOutputBytes.map(v => v.value)),
    bindings?=command.bindings,
  )
  let template_id = context.store_template(plan)
  let result : Json = {
    "templateId": template_id,
    "revision": revision,
    "schema": plan.schema_json(),
    "diagnostics": plan.diagnostics_json(),
  }
  result.stringify()
}

///|
fn pdf_generate_template(
  context : Context,
  _session : @model.PdfSession,
  input : Json,
) -> String raise @failure.Failure {
  let command : @proto.GeneratePdfTemplateRequest = @common.request(input)
  let base_plan = context.find_template(command.templateId)
  let missing_mode = check_missing_policy(command.missing)
  let timezone_offset_minutes : Int32 = match command.timezoneOffsetMinutes {
    Some(num) => {
      let raw = num.value
      let int_val = raw.to_int()
      guard raw >= -840.0 && raw <= 840.0 && int_val.to_double() == raw else {
        @failure.reject(
          "invalid-operation",
          "timezoneOffsetMinutes must be an integer between -840 and 840",
          part="timezoneOffsetMinutes",
        )
      }
      int_val
    }
    None => 0
  }
  let default_date = command.defaultDate.unwrap_or("")
  let lim = command.limits
  let (bytes, diagnostics) = base_plan.generate_opts(
    command.data,
    missing?=missing_mode,
    max_depth?=lim.bind(l => l.maxDepth.map(v => v.value)),
    max_expanded_units?=lim.bind(l => l.maxExpandedUnits.map(v => v.value)),
    max_decoded_image_bytes?=lim.bind(l => {
      l.maxDecodedImageBytes.map(v => v.value)
    }),
    max_output_bytes?=lim.bind(l => l.maxOutputBytes.map(v => v.value)),
    timezone_offset_minutes~,
    default_date~,
  )
  let slot = context.output.add(bytes)
  let result : Json = { "bytes": slot, "diagnostics": diagnostics }
  result.stringify()
}

///|
fn check_candidate_operations(
  summary : Json,
  commands : Array[Json],
) -> Unit raise @failure.Failure {
  guard summary is Object(summary_obj) &&
    summary_obj.get("operations") is Some(Array(expected_ops)) else {
    return
  }
  guard expected_ops.length() == commands.length() else {
    @failure.reject(
      "invalid-operation",
      "Committed batch commands do not match previewed candidate",
      part="commands",
    )
  }
  for i in 0..<expected_ops.length() {
    let matches = match (expected_ops[i], commands[i]) {
      (String(expected_op), Object(cmd_obj)) =>
        cmd_obj.get("operation") is Some(String(actual_op)) &&
        actual_op == expected_op
      _ => false
    }
    guard matches else {
      @failure.reject(
        "invalid-operation",
        "Committed batch commands do not match previewed candidate",
        part="commands[\{i}]",
      )
    }
  }
}

///|
fn pdf_execute_batch(
  context : Context,
  session : @model.PdfSession,
  input : Json,
) -> String raise @failure.Failure {
  let command : @proto.ExecuteBatchPdfRequest = @common.request(input)
  let revision = command.revision.value
  let dry_run = command.dryRun.unwrap_or(false)
  if dry_run && command.candidateId is Some(_) {
    @failure.reject(
      "invalid-operation",
      "Cannot combine dryRun with candidateId",
      part="candidateId",
    )
  }
  let current_revision = session.current_revision()
  guard revision == current_revision else {
    @failure.reject("stale-revision", "PDF revision changed")
  }
  let max_packed = session.budget.fileBytes.min(@common.MaxPackedTotalBytes)
  let attachments = match command.attachments {
    Some(slot) => {
      let packed = context.inputs.read(slot.slot, max_packed)
      @common.unpack_indexed_attachments(
        packed,
        max_count=MaxPdfBatchAttachments,
        max_total_bytes=max_packed,
      )
    }
    None => []
  }
  let options : Json = { "label": Json(command.label) }
  let fingerprint = @common.candidate_fingerprint(
    command.commands,
    attachments,
    options,
  )
  if command.candidateId is Some(cid) {
    let cached = context.candidates.verify(cid, revision, fingerprint)
    check_candidate_operations(cached.summary, command.commands)
    let recheck = session.execute_batch(
      revision,
      command.label,
      command.commands,
      attachments~,
      dry_run=true,
    )
    let digest_ok = match recheck.candidateBytes {
      Some(bytes) => @common.bytes_digest(bytes) == cached.output_digest
      None => !cached.changed
    }
    guard recheck.error is None &&
      recheck.changed == cached.changed &&
      digest_ok else {
      @failure.reject(
        "candidate-mismatch", "Execution output diverges from previewed candidate; preview again",
      )
    }
    context.candidates.remove(cid)
  }
  let batch = session.execute_batch(
    revision,
    command.label,
    command.commands,
    attachments~,
    dry_run~,
  )
  let candidate_id : Json = if dry_run {
    match batch.candidateBytes {
      Some(bytes) =>
        ToJson::to_json(
          context.candidates.store(
            revision,
            bytes,
            batch.summary,
            fingerprint,
            batch.changed,
          ),
        )
      None => Json::null()
    }
  } else {
    if batch.committed {
      context.candidates.clear()
    }
    Json::null()
  }
  let error_json : Json = match batch.error {
    Some(err) => ToJson::to_json(err)
    None => Json::null()
  }
  let result : Json = {
    "committed": batch.committed,
    "dryRun": batch.dryRun,
    "changed": batch.changed,
    "revision": batch.revision,
    "appliedSteps": batch.appliedSteps,
    "candidateId": candidate_id,
    "summary": batch.summary,
    "state": batch.state,
    "error": error_json,
  }
  result.stringify()
}

///|
let p31_p35_handlers : Map[
  String,
  (Context, @model.PdfSession, Json) -> String raise @failure.Failure,
] = {
  "pdfPageGeometryIndex": pdf_page_geometry_index,
  "compilePdfTemplate": pdf_compile_template,
  "generatePdfTemplate": pdf_generate_template,
  "executeBatchPdf": pdf_execute_batch,
}
