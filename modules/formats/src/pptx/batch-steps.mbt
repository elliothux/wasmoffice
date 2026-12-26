///|
fn batch_req_str(
  fields : Map[String, Json],
  key : String,
) -> String raise @failure.Failure {
  match fields.get(key) {
    Some(String(s)) => s
    _ => @failure.reject("invalid-operation", "Expected string field '\{key}'")
  }
}

///|
fn batch_opt_str(
  fields : Map[String, Json],
  key : String,
) -> String? raise @failure.Failure {
  match fields.get(key) {
    None => None
    Some(String(s)) => Some(s)
    Some(_) =>
      @failure.reject("invalid-operation", "Field '\{key}' must be a string")
  }
}

///|
fn batch_nullable_str(
  fields : Map[String, Json],
  key : String,
) -> String? raise @failure.Failure {
  match fields.get(key) {
    Some(Null) => None
    Some(String(s)) => Some(s)
    _ =>
      @failure.reject(
        "invalid-operation",
        "Field '\{key}' must be a string or null",
      )
  }
}

///|
fn batch_req_num(
  fields : Map[String, Json],
  key : String,
) -> Double raise @failure.Failure {
  match fields.get(key) {
    Some(Number(n, ..)) if !n.is_nan() && !n.is_inf() => n
    _ =>
      @failure.reject(
        "invalid-operation",
        "Expected finite number field '\{key}'",
      )
  }
}

///|
fn batch_opt_num(
  fields : Map[String, Json],
  key : String,
) -> Double? raise @failure.Failure {
  match fields.get(key) {
    None => None
    Some(Number(n, ..)) if !n.is_nan() && !n.is_inf() => Some(n)
    Some(_) =>
      @failure.reject(
        "invalid-operation",
        "Field '\{key}' must be a finite number",
      )
  }
}

///|
fn batch_req_int(
  fields : Map[String, Json],
  key : String,
) -> Int32 raise @failure.Failure {
  match fields.get(key) {
    Some(Number(n, ..)) if !n.is_nan() &&
      !n.is_inf() &&
      n.floor() == n &&
      n >= -2147483648.0 &&
      n <= 2147483647.0 => n.to_int()
    _ => @failure.reject("invalid-operation", "Expected integer field '\{key}'")
  }
}

///|
fn batch_opt_int(
  fields : Map[String, Json],
  key : String,
) -> Int32? raise @failure.Failure {
  match fields.get(key) {
    None => None
    Some(_) => Some(batch_req_int(fields, key))
  }
}

///|
fn batch_req_bool(
  fields : Map[String, Json],
  key : String,
) -> Bool raise @failure.Failure {
  match fields.get(key) {
    Some(True) => true
    Some(False) => false
    _ => @failure.reject("invalid-operation", "Expected boolean field '\{key}'")
  }
}

///|
fn batch_opt_bool(
  fields : Map[String, Json],
  key : String,
) -> Bool? raise @failure.Failure {
  match fields.get(key) {
    None => None
    Some(True) => Some(true)
    Some(False) => Some(false)
    Some(_) =>
      @failure.reject("invalid-operation", "Field '\{key}' must be a boolean")
  }
}

///|
fn batch_req_obj(
  fields : Map[String, Json],
  key : String,
) -> Map[String, Json] raise @failure.Failure {
  match fields.get(key) {
    Some(Object(map)) => map
    _ => @failure.reject("invalid-operation", "Expected object field '\{key}'")
  }
}

///|
fn batch_read_attachment(
  fields : Map[String, Json],
  key : String,
  attachments : Array[Bytes],
) -> Bytes raise @failure.Failure {
  let idx = batch_req_int(fields, key)
  guard idx >= 0 && idx < attachments.length() else {
    @failure.reject("invalid-operation", "Attachment index \{idx} out of range")
  }
  let bytes = attachments[idx]
  guard bytes.length() <= ImageInputBytes else {
    @failure.reject("limit-exceeded", "Attachment exceeds image byte budget")
  }
  bytes
}

///|
fn batch_parse_spacing(
  fields : Map[String, Json],
  key : String,
) -> TextSpacing? raise @failure.Failure {
  match fields.get(key) {
    None => None
    Some(Object(s)) =>
      Some({ unit: batch_req_str(s, "unit"), value: batch_req_num(s, "value"), })
    Some(_) =>
      @failure.reject("invalid-operation", "Invalid spacing field '\{key}'")
  }
}

///|
fn batch_parse_text_format(
  fields : Map[String, Json],
) -> TextFormat raise @failure.Failure {
  TextFormat::new(
    font?=batch_opt_str(fields, "font"),
    size?=batch_opt_num(fields, "size"),
    spacing?=batch_opt_num(fields, "spacing"),
    bold?=batch_opt_bool(fields, "bold"),
    italic?=batch_opt_bool(fields, "italic"),
    color?=batch_opt_str(fields, "color"),
    underline?=batch_opt_bool(fields, "underline"),
    strike?=batch_opt_bool(fields, "strike"),
    highlight?=batch_opt_str(fields, "highlight"),
    script?=batch_opt_str(fields, "script"),
  )
}

///|
fn batch_parse_paragraph_format(
  fields : Map[String, Json],
) -> ParagraphFormat raise @failure.Failure {
  ParagraphFormat::new(
    left?=batch_opt_num(fields, "left"),
    right?=batch_opt_num(fields, "right"),
    first?=batch_opt_num(fields, "first"),
    before?=batch_parse_spacing(fields, "before"),
    after?=batch_parse_spacing(fields, "after"),
    line?=batch_parse_spacing(fields, "line"),
    level?=batch_opt_int(fields, "level"),
    rtl?=batch_opt_bool(fields, "rtl"),
  )
}

///|
fn batch_apply_select(
  candidate : Session,
  fields : Map[String, Json],
) -> Unit raise @failure.Failure {
  let slide = batch_req_str(fields, "slide")
  let object = batch_opt_str(fields, "object").unwrap_or("")
  let mode = batch_opt_str(fields, "mode").unwrap_or("object")
  let anchor = batch_opt_int(fields, "anchor").unwrap_or(0)
  let focus = batch_opt_int(fields, "focus").unwrap_or(0)
  let objects : Array[String]? = match fields.get("objects") {
    None | Some(Null) => None
    Some(Array(items)) => {
      let arr : Array[String] = []
      for item in items {
        match item {
          String(id) => arr.push(id)
          _ =>
            @failure.reject(
              "invalid-object", "Selection objects must be strings",
            )
        }
      }
      Some(arr)
    }
    Some(_) =>
      @failure.reject("invalid-object", "Selection objects must be an array")
  }
  ignore(
    candidate.select(
      candidate.revision,
      slide,
      object,
      mode,
      anchor,
      focus,
      objects~,
    ),
  )
}

///|
fn batch_apply_object_change(
  candidate : Session,
  change : Map[String, Json],
  probe : @layout.TextProbe,
  profile : Map[String, String],
  attachments : Array[Bytes],
) -> Unit raise @failure.Failure {
  let action = batch_req_str(change, "action")
  if action == "move" || action == "transform" {
    let rev = candidate.revision
    let gid = candidate.begin_gesture(rev, "transform")
    errdefer {
      candidate.candidate = None
    }
    let box = candidate.current().selection_box(candidate.selection.objects)
    let x = match batch_opt_num(change, "x") {
      Some(v) => v
      None => box.x + batch_opt_num(change, "dx").unwrap_or(0.0)
    }
    let y = match batch_opt_num(change, "y") {
      Some(v) => v
      None => box.y + batch_opt_num(change, "dy").unwrap_or(0.0)
    }
    let w = batch_opt_num(change, "width").unwrap_or(box.width)
    let h = batch_opt_num(change, "height").unwrap_or(box.height)
    ignore(
      candidate.transform(
        rev,
        gid,
        x,
        y,
        w,
        h,
        slide_position=true,
        query=false,
      ),
    )
    ignore(candidate.finish(rev, gid, probe, profile))
    return
  }
  let edit : ObjectEdit = match action {
    "insert" =>
      Insert(
        batch_req_str(change, "kind"),
        batch_req_num(change, "x"),
        batch_req_num(change, "y"),
        batch_req_num(change, "width"),
        batch_req_num(change, "height"),
        batch_opt_str(change, "text").unwrap_or(""),
      )
    "insertPlaceholder" =>
      InsertPlaceholder(
        batch_req_str(change, "type"),
        batch_req_num(change, "x"),
        batch_req_num(change, "y"),
        batch_req_num(change, "width"),
        batch_req_num(change, "height"),
        batch_opt_str(change, "text").unwrap_or(""),
      )
    "delete" => Remove
    "duplicate" =>
      Duplicate(batch_req_num(change, "dx"), batch_req_num(change, "dy"))
    "rotate" => Rotate(batch_req_num(change, "angle"))
    "flip" =>
      match batch_req_str(change, "axis") {
        "horizontal" => Flip(true)
        "vertical" => Flip(false)
        _ => @failure.reject("invalid-operation", "Unknown flip axis")
      }
    "layer" => Layer(batch_req_str(change, "order"))
    "align" =>
      Align(
        batch_req_str(change, "alignment"),
        batch_req_str(change, "relativeTo"),
      )
    "distribute" =>
      Distribute(
        batch_req_str(change, "axis"),
        batch_req_str(change, "relativeTo"),
      )
    "fill" => Fill(batch_nullable_str(change, "color"))
    "stroke" =>
      Stroke(
        batch_nullable_str(change, "color"),
        batch_req_num(change, "width"),
      )
    "fillOpacity" => FillOpacity(batch_req_num(change, "opacity"))
    "strokeOpacity" => StrokeOpacity(batch_req_num(change, "opacity"))
    "strokeDash" => StrokeDash(batch_nullable_str(change, "dash"))
    "shapeType" => ShapeType(batch_req_str(change, "preset"))
    "textAnchor" => TextAnchor(batch_req_str(change, "anchor"))
    "textWrap" => TextWrap(batch_req_bool(change, "wrap"))
    "textFit" => TextFit(batch_req_str(change, "fit"))
    "textFormat" =>
      TextFormat(batch_parse_text_format(batch_req_obj(change, "format")))
    "textAlign" => TextAlign(batch_req_str(change, "alignment"))
    "textParagraph" =>
      TextParagraph(
        batch_parse_paragraph_format(batch_req_obj(change, "format")),
      )
    "clearTextFormat" => ClearTextFormat
    "clearParagraphFormat" => ClearParagraphFormat
    "visibility" =>
      Visibility(
        batch_req_str(change, "slide"),
        batch_req_str(change, "object"),
        batch_req_bool(change, "hidden"),
      )
    "group" => Group
    "ungroup" => Ungroup
    "insertImage" =>
      if change.contains("svgBytes") {
        InsertSvgImage(
          batch_read_attachment(change, "bytes", attachments),
          batch_read_attachment(change, "svgBytes", attachments),
          batch_req_num(change, "x"),
          batch_req_num(change, "y"),
          batch_req_num(change, "width"),
          batch_req_num(change, "height"),
        )
      } else {
        InsertImage(
          batch_read_attachment(change, "bytes", attachments),
          batch_req_num(change, "x"),
          batch_req_num(change, "y"),
          batch_req_num(change, "width"),
          batch_req_num(change, "height"),
        )
      }
    "insertCustomShape" => {
      let raw_commands = match change.get("commands") {
        Some(Array(items)) if !items.is_empty() && items.length() <= 2048 =>
          items
        _ =>
          @failure.reject(
            "invalid-operation", "Expected non-empty commands array",
          )
      }
      let commands : Array[CustomPathCommand] = []
      for raw in raw_commands {
        guard raw is Object(fields) else {
          @failure.reject("invalid-operation", "Invalid custom path command")
        }
        commands.push(
          match batch_req_str(fields, "op") {
            "moveTo" =>
              MoveTo(batch_req_num(fields, "x"), batch_req_num(fields, "y"))
            "lineTo" =>
              LineTo(batch_req_num(fields, "x"), batch_req_num(fields, "y"))
            "quadTo" =>
              QuadTo(
                batch_req_num(fields, "cx"),
                batch_req_num(fields, "cy"),
                batch_req_num(fields, "x"),
                batch_req_num(fields, "y"),
              )
            "cubicTo" =>
              CubicTo(
                batch_req_num(fields, "c1x"),
                batch_req_num(fields, "c1y"),
                batch_req_num(fields, "c2x"),
                batch_req_num(fields, "c2y"),
                batch_req_num(fields, "x"),
                batch_req_num(fields, "y"),
              )
            "close" => Close
            _ =>
              @failure.reject(
                "invalid-operation", "Unknown custom path command",
              )
          },
        )
      }
      InsertCustomShape(
        batch_req_num(change, "x"),
        batch_req_num(change, "y"),
        batch_req_num(change, "width"),
        batch_req_num(change, "height"),
        batch_req_num(change, "pathWidth"),
        batch_req_num(change, "pathHeight"),
        commands,
        batch_opt_str(change, "text").unwrap_or(""),
      )
    }
    "replaceImage" =>
      ReplaceImage(
        batch_req_str(change, "object"),
        batch_read_attachment(change, "bytes", attachments),
      )
    "hyperlink" =>
      match change.get("link") {
        Some(Null) => Hyperlink("none", "")
        Some(Object(link)) =>
          Hyperlink(batch_req_str(link, "kind"), batch_req_str(link, "target"))
        _ =>
          @failure.reject(
            "invalid-operation", "Hyperlink requires link object or null",
          )
      }
    "insertExternalMedia" | "fillExternalMedia" | "insertMedia" | "fillMedia" =>
      @failure.reject(
        "forbidden-operation",
        "Object action '\{action}' is not allowed in executeBatchPptx",
      )
    _ =>
      @failure.reject(
        "invalid-operation",
        "Unsupported batch object action '\{action}'",
      )
  }
  ignore(candidate.edit_objects(candidate.revision, edit, probe, profile))
}

///|
fn batch_apply_slide_change(
  candidate : Session,
  slide : String,
  change : Map[String, Json],
  probe : @layout.TextProbe,
  profile : Map[String, String],
  attachments : Array[Bytes],
) -> Unit raise @failure.Failure {
  let action = batch_req_str(change, "action")
  let edit : SlideEdit = match action {
    "add" => AddSlide
    "copy" => CopySlide
    "delete" => DeleteSlide
    "move" => MoveSlide(batch_req_int(change, "index"))
    "hidden" => HideSlide(batch_req_bool(change, "hidden"))
    "notes" => Notes(batch_req_str(change, "text"))
    "size" =>
      Size(batch_req_num(change, "width"), batch_req_num(change, "height"))
    "layout" => ApplyLayout(batch_req_str(change, "id"))
    "resetLayout" => ResetLayout
    "sectionAdd" => AddSection(batch_req_str(change, "name"))
    "sectionRename" =>
      RenameSection(batch_req_str(change, "id"), batch_req_str(change, "name"))
    "sectionRemove" => RemoveSection(batch_req_str(change, "id"))
    "sectionRemoveAll" => RemoveSections
    "sectionDelete" => DeleteSection(batch_req_str(change, "id"))
    "sectionMove" =>
      MoveSection(batch_req_str(change, "id"), batch_req_int(change, "index"))
    "themeColor" =>
      ThemeColor(batch_req_str(change, "slot"), batch_req_str(change, "color"))
    "themeFont" =>
      ThemeFont(
        batch_req_str(change, "kind"),
        batch_req_str(change, "script"),
        batch_req_str(change, "font"),
      )
    "firstSlideNumber" => FirstSlideNumber(batch_req_num(change, "number"))
    "background" =>
      match change.get("value") {
        Some(Null) => Background(None)
        Some(Object(bg)) if batch_req_str(bg, "kind") == "solid" =>
          Background(Some(Solid(batch_req_str(bg, "color"))))
        _ =>
          @failure.reject(
            "invalid-operation", "Unsupported batch background edit",
          )
      }
    "backgroundImage" =>
      BackgroundImage(
        batch_read_attachment(change, "bytes", attachments),
        batch_req_str(change, "mode"),
      )
    _ =>
      @failure.reject(
        "invalid-operation",
        "Unsupported batch slide action '\{action}'",
      )
  }
  ignore(
    candidate.edit_slides(candidate.revision, slide, edit, probe~, profile~),
  )
}

///|
fn batch_apply_step(
  candidate : Session,
  operation : String,
  fields : Map[String, Json],
  probe : @layout.TextProbe,
  profile : Map[String, String],
  attachments : Array[Bytes],
) -> Unit raise @failure.Failure {
  match operation {
    "selectPptx" => batch_apply_select(candidate, fields)
    "editPptxText" => {
      if fields.get("slide") is Some(String(slide)) &&
        fields.get("object") is Some(String(object)) {
        let anchor = batch_opt_int(fields, "anchor").unwrap_or(0)
        let focus = batch_opt_int(fields, "focus").unwrap_or(anchor)
        ignore(
          candidate.select(
            candidate.revision,
            slide,
            object,
            "text",
            anchor,
            focus,
          ),
        )
      }
      if batch_opt_str(fields, "action") == Some("delete") {
        ignore(
          candidate.delete(
            candidate.revision,
            batch_opt_bool(fields, "backward").unwrap_or(true),
            probe,
            profile,
          ),
        )
      } else {
        ignore(
          candidate.replace(
            candidate.revision,
            batch_req_str(fields, "text"),
            probe,
            profile,
          ),
        )
      }
    }
    "formatPptxText" => {
      let edit = if batch_opt_bool(fields, "clear").unwrap_or(false) {
        ClearTextFormat
      } else {
        TextFormat(batch_parse_text_format(batch_req_obj(fields, "format")))
      }
      ignore(candidate.edit_objects(candidate.revision, edit, probe, profile))
    }
    "formatPptxParagraph" =>
      if batch_opt_bool(fields, "clear").unwrap_or(false) {
        ignore(
          candidate.edit_objects(
            candidate.revision,
            ClearParagraphFormat,
            probe,
            profile,
          ),
        )
      } else {
        if batch_opt_str(fields, "alignment") is Some(align) {
          ignore(
            candidate.edit_objects(
              candidate.revision,
              TextAlign(align),
              probe,
              profile,
            ),
          )
        }
        if fields.get("format") is Some(Object(fmt)) {
          ignore(
            candidate.edit_objects(
              candidate.revision,
              TextParagraph(batch_parse_paragraph_format(fmt)),
              probe,
              profile,
            ),
          )
        }
      }
    "editPptxObjects" =>
      batch_apply_object_change(
        candidate,
        batch_req_obj(fields, "change"),
        probe,
        profile,
        attachments,
      )
    "editPptxSlides" =>
      batch_apply_slide_change(
        candidate,
        batch_req_str(fields, "slide"),
        batch_req_obj(fields, "change"),
        probe,
        profile,
        attachments,
      )
    _ =>
      @failure.reject(
        "forbidden-operation",
        "Operation '\{operation}' is not allowed inside executeBatchPptx",
      )
  }
}

///|
const PptxGeometryBudget : Int32 = 65536

///|
fn matrix_to_array(m : @layout.Matrix) -> Array[Double] {
  [m.a, m.b, m.c, m.d, m.e, m.f]
}

///|
fn matrix_is_transformed(m : @layout.Matrix) -> Bool {
  (m.a - 1.0).abs() > 1.0e-6 ||
  m.b.abs() > 1.0e-6 ||
  m.c.abs() > 1.0e-6 ||
  (m.d - 1.0).abs() > 1.0e-6
}

///|
/// Builds a read-only `@layout.PageGeometryIndex` snapshot for the requested
/// slide (by part path or 0-based page index, defaulting to the active slide).
/// Includes object transforms/zIndex/readOnly, table bounds/merged cells, and
/// cached text lines/carets when `self.view` matches the requested slide and revision.
pub fn Session::page_geometry_index(
  self : Session,
  revision : Int32,
  slide~ : String? = None,
  page~ : Int32? = None,
) -> @layout.PageGeometryIndex raise @failure.Failure {
  self.check_revision(revision)
  let (page_idx, target_slide) = match (slide, page) {
    (Some(part), opt_page) if !part.is_empty() => {
      let idx = self.index(part)
      if opt_page is Some(p) && p != idx {
        @failure.reject(
          "invalid-slide",
          "Slide path '\{part}' does not match page index \{p}",
        )
      }
      (idx, self.source_slide(part))
    }
    (_, Some(p)) => {
      guard p >= 0 && p < self.slides.length() else {
        @failure.reject("invalid-page", "Unknown geometry index page")
      }
      (p, self.slides[p])
    }
    _ => {
      let current = self.current()
      (self.index(current.tree.part), current)
    }
  }
  let objects : Array[@layout.GeometryObject] = []
  let tables : Array[@layout.GeometryTable] = []
  let mut merged_total : Int32 = 0
  for z_index, obj in target_slide.objects {
    if obj.hidden {
      continue
    }
    guard obj.geometry is Some(g) else { continue }
    guard objects.length() < PptxGeometryBudget else {
      @failure.reject(
        "limit-exceeded", "Page geometry objects exceed 65536 budget",
      )
    }
    objects.push({
      id: obj.id,
      kind: obj.kind,
      x: g.x,
      y: g.y,
      width: g.width,
      height: g.height,
      transform: matrix_to_array(g.matrix),
      zIndex: z_index,
      readOnly: !obj.read_only.is_empty() || !target_slide.read_only.is_empty(),
    })
    if obj.table is Some(tbl) {
      guard tables.length() < PptxGeometryBudget else {
        @failure.reject(
          "limit-exceeded", "Page geometry tables exceed 65536 budget",
        )
      }
      let row_bounds : Array[Double] = [0.0]
      let mut ry = 0.0
      for row in tbl.rows {
        ry += row.height
        row_bounds.push(ry)
      }
      let col_bounds : Array[Double] = [0.0]
      let mut cx = 0.0
      for w in tbl.widths {
        cx += w
        col_bounds.push(cx)
      }
      let merged : Array[@layout.GeometryMergedCell] = []
      for r, row in tbl.rows {
        for c, cell in row.cells {
          if cell.owner() && (cell.row_span > 1 || cell.column_span > 1) {
            merged_total += 1
            guard merged_total <= PptxGeometryBudget else {
              @failure.reject(
                "limit-exceeded", "Page geometry merged cells exceed 65536 budget",
              )
            }
            merged.push({
              row: r,
              col: c,
              rowSpan: cell.row_span,
              colSpan: cell.column_span,
              bounds: {
                x: tbl.column_left(c, cell.column_span),
                y: row_bounds[r],
                width: tbl.width(c, cell),
                height: tbl.height(r, cell),
              },
            })
          }
        }
      }
      tables.push({
        id: obj.id,
        x: g.x,
        y: g.y,
        width: g.width,
        height: g.height,
        rowBounds: row_bounds,
        colBounds: col_bounds,
        mergedCells: merged,
      })
    }
  }
  let lines : Array[@layout.GeometryLine] = []
  let mut layout_id : Int32 = 0
  let mut caret_total : Int32 = 0
  if self.view is Some(view) &&
    view.revision == self.revision &&
    view.slide == target_slide.tree.part {
    layout_id = view.id
    let mut global_line_idx : Int32 = 0
    for tg in view.texts {
      let obj_reason = target_slide
        .find_object(tg.object)
        .map(o => o.text_selection_reason())
        .unwrap_or("")
      for line in tg.lines {
        let m = tg.line_matrix(line)
        let (lx, ly) = m.point(line.x, line.y)
        let clip = line.cellClip.map(c => {
          let (cx0, cy0) = m.point(c.x, c.y)
          let (cx1, cy1) = m.point(c.x + c.width, c.y + c.height)
          @layout.GeometryRect::{
            x: cx0.min(cx1),
            y: cy0.min(cy1),
            width: (cx1 - cx0).abs(),
            height: (cy1 - cy0).abs(),
          }
        })
        let carets : Array[@layout.GeometryCaret] = []
        let count = line.carets.length()
        for ci, c in line.carets {
          if ci > 0 && ci + 1 < count && (c.before - c.after).abs() > 1.0e-4 {
            caret_total += 1
            guard caret_total <= PptxGeometryBudget else {
              @failure.reject(
                "limit-exceeded", "Page geometry carets exceed 65536 budget",
              )
            }
            let (bx, by) = m.point(c.before, line.y)
            carets.push({
              offset: c.offset,
              x: bx,
              y: by,
              height: line.height,
              affinity: "before",
              bidiLevel: Some(line.baseLevel),
              frameStart: None,
            })
          }
          caret_total += 1
          guard caret_total <= PptxGeometryBudget else {
            @failure.reject(
              "limit-exceeded", "Page geometry carets exceed 65536 budget",
            )
          }
          let (ax, ay) = m.point(c.after, line.y)
          carets.push({
            offset: c.offset,
            x: ax,
            y: ay,
            height: line.height,
            affinity: "after",
            bidiLevel: Some(line.baseLevel),
            frameStart: None,
          })
        }
        lines.push({
          paragraph: line.paragraph,
          lineIndex: global_line_idx,
          x: lx,
          y: ly,
          width: line.width,
          height: line.height,
          vertical: if matrix_is_transformed(m) {
            Some(matrix_to_array(m))
          } else {
            None
          },
          baseLevel: line.baseLevel,
          cellClip: clip,
          readOnlyReason: obj_reason,
          carets,
        })
        global_line_idx += 1
      }
    }
  }
  {
    revision: self.revision,
    layoutId: layout_id,
    page: page_idx,
    width: self.width,
    height: self.height,
    objects,
    lines,
    tables,
  }
}
