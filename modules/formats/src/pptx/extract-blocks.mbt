///|
const ExtractLimitMax : Int32 = 256

///|
const ExtractMaxBytes : Int32 = 1048576

///|
fn make_pptx_anchor(
  slide_part : String,
  slide_index : Int32,
  object_path : String,
  start_utf16~ : Int32? = None,
  end_utf16~ : Int32? = None,
) -> Json {
  let fields : Map[String, Json] = {
    "kind": "pptx",
    "slidePart": slide_part,
    "slideIndex": slide_index,
    "objectPath": object_path,
  }
  if start_utf16 is Some(start) {
    fields["startUtf16"] = Json(start)
  }
  if end_utf16 is Some(end) {
    fields["endUtf16"] = Json(end)
  }
  Json::object(fields)
}

///|
fn object_inheritance_source(slide : Slide, object : Object) -> String {
  if object.source.tree.part == slide.tree.part {
    "slide"
  } else if object.source.tree.document.nodes()[0].name == "sldLayout" {
    "layout"
  } else {
    "master"
  }
}

///|
fn object_local_id(object : Object) -> String {
  if !object.parent.is_empty() && object.id.has_prefix(object.parent + "/") {
    object.id[object.parent.length() + 1:].to_owned()
  } else if object.id.has_prefix(object.source.tree.part + "#") {
    object.id[object.source.tree.part.length() + 1:].to_owned()
  } else {
    object.id
  }
}

///|
fn slide_object_paths(slide : Slide) -> Map[String, String] {
  let by_id : Map[String, Object] = Map([])
  for obj in slide.objects {
    if !by_id.contains(obj.id) {
      by_id[obj.id] = obj
    }
  }
  let paths : Map[String, String] = Map([])
  for obj in slide.objects {
    let segments : Array[String] = [object_local_id(obj)]
    let mut parent = obj.parent
    let mut depth = 0
    while !parent.is_empty() && depth < 32 {
      match by_id.get(parent) {
        Some(p) => {
          segments.push(object_local_id(p))
          parent = p.parent
          depth += 1
        }
        None => break
      }
    }
    let joined = segments.rev().join("/")
    let source = object_inheritance_source(slide, obj)
    paths[obj.id] = if source == "slide" {
      joined
    } else {
      source + ":" + joined
    }
  }
  paths
}

///|
fn extract_paragraphs_json(
  paragraphs : Array[TextParagraph],
  slide_part : String,
  slide_index : Int32,
  object_path : String,
  base_offset : Int32,
) -> (Array[Json], String) {
  let items : Array[Json] = []
  let texts : Array[String] = []
  let mut cursor = base_offset
  for p_index, paragraph in paragraphs {
    if p_index > 0 {
      cursor += 1
    }
    let p_start = cursor
    let runs_json : Array[Json] = []
    let p_buf = StringBuilder()
    for run in paragraph.runs {
      let r_start = cursor
      let r_end = r_start + run.text.length()
      cursor = r_end
      p_buf.write_string(run.text)
      let style = run.style()
      let run_fields : Map[String, Json] = {
        "text": Json(run.text),
        "font": Json(style.font),
        "size": Json(style.size),
        "color": Json(style.color),
        "bold": Json(style.font.split("|").any(part => part == "bold")),
        "italic": Json(style.font.split("|").any(part => part == "italic")),
        "startUtf16": Json(r_start),
        "endUtf16": Json(r_end),
      }
      if run.math is Some(formula) {
        run_fields["mathLinearText"] = Json(formula.expression.linear_text())
      }
      runs_json.push(Json::object(run_fields))
    }
    let p_text = p_buf.to_string()
    texts.push(p_text)
    items.push({
      "text": p_text,
      "align": paragraph.align,
      "level": paragraph.level,
      "rtl": paragraph.rtl,
      "bullet": paragraph.bullet,
      "startUtf16": p_start,
      "endUtf16": cursor,
      "location": make_pptx_anchor(
        slide_part,
        slide_index,
        object_path,
        start_utf16=Some(p_start),
        end_utf16=Some(cursor),
      ),
      "runs": Json::array(runs_json),
    })
  }
  (items, texts.join("\n"))
}

///|
fn extract_table_json(
  object : Object,
  table : DrawingTable,
  slide_part : String,
  slide_index : Int32,
  object_path : String,
) -> (Json, String) {
  let cells_json : Array[Json] = []
  let cell_texts : Array[String] = []
  let mut offset = 0
  for r, row in table.rows {
    for c, cell in row.cells {
      if cell.owner() {
        let cell_obj = object.table_cell(cell)
        let (paragraphs_json, text) = extract_paragraphs_json(
          cell_obj.paragraphs,
          slide_part,
          slide_index,
          object_path,
          offset,
        )
        let start = offset
        let end = start + text.length()
        offset = end + 1
        cell_texts.push(text)
        cells_json.push({
          "row": r,
          "column": c,
          "rowSpan": cell.row_span,
          "columnSpan": cell.column_span,
          "text": text,
          "startUtf16": start,
          "endUtf16": end,
          "location": make_pptx_anchor(
            slide_part,
            slide_index,
            object_path,
            start_utf16=Some(start),
            end_utf16=Some(end),
          ),
          "paragraphs": Json::array(paragraphs_json),
        })
      }
    }
  }
  let table_json : Json = {
    "rows": table.rows.length(),
    "columns": table.widths.length(),
    "rtl": table.rtl,
    "widths": Json::array(table.widths.map(w => Json(w))),
    "cells": Json::array(cells_json),
  }
  (table_json, cell_texts.join("\n"))
}

///|
fn extract_resources_json(object : Object) -> Array[Json] {
  let resources : Array[Json] = []
  if object.image is Some(key) {
    resources.push({ "kind": "image", "ref": key })
  }
  if object.metafile is Some(file) {
    resources.push({ "kind": "metafile", "ref": file.identity })
  }
  if object.media is Some(media) && !media.key.is_empty() {
    resources.push({
      "kind": media.kind,
      "ref": media.key,
      "contentType": media.content_type,
    })
  }
  if object.chart is Some(chart) {
    resources.push({
      "kind": "chart",
      "ref": chart.part,
      "workbook": chart.workbook,
    })
  }
  for paragraph in object.paragraphs {
    if paragraph.picture is Some((key, _)) {
      resources.push({ "kind": "bulletImage", "ref": key })
    }
  }
  resources
}

///|
fn extract_unknown_record(
  object : Object,
  slide_part : String,
  slide_index : Int32,
  object_path : String,
) -> Json? {
  let has_gap = object.kind == "unsupported" ||
    object.missing_drawable() ||
    (!object.diagnostic.is_empty() && !object.approximate)
  if !has_gap {
    return None
  }
  let type_name = if object.kind == "unsupported" {
    let graphic_uri = object.source
      .child("graphic")
      .bind(g => g.child("graphicData"))
      .bind(d => d.node.attribute("uri")) catch {
        _ => None
      }
    graphic_uri.unwrap_or(object.source.node.qualified)
  } else {
    object.kind
  }
  let gap = if !object.diagnostic.is_empty() {
    object.diagnostic
  } else if object.geometry_missing {
    "Object bounds cannot be resolved"
  } else {
    "Unsupported object kind"
  }
  Some({
    "type": type_name,
    "location": make_pptx_anchor(slide_part, slide_index, object_path),
    "gap": gap,
  })
}

///|
fn extract_object_node(
  slide : Slide,
  slide_index : Int32,
  object : Object,
  z_order : Int32,
  paths : Map[String, String],
  children_by_parent : Map[String, Array[(Int32, Object)]],
  unknown_records : Array[Json],
) -> (Json, String) {
  let slide_part = slide.tree.part
  let object_path = paths.get(object.id).unwrap_or(object.id)
  let source_kind = object_inheritance_source(slide, object)
  let child_entries = children_by_parent.get(object.id).unwrap_or([])
  let children_json : Array[Json] = []
  let child_texts : Array[String] = []
  for entry in child_entries {
    let (child_z, child) = entry
    let (child_json, child_text) = extract_object_node(
      slide, slide_index, child, child_z, paths, children_by_parent, unknown_records,
    )
    children_json.push(child_json)
    if !child_text.is_empty() {
      child_texts.push(child_text)
    }
  }
  let (table_json, table_text) = match object.table {
    Some(table) => {
      let (tbl, txt) = extract_table_json(
        object, table, slide_part, slide_index, object_path,
      )
      (Some(tbl), txt)
    }
    None => (None, "")
  }
  let (paragraphs_json, plain_text) = if object.table is Some(_) {
    ([], "")
  } else {
    extract_paragraphs_json(
      object.paragraphs,
      slide_part,
      slide_index,
      object_path,
      0,
    )
  }
  let own_text = if object.table is Some(_) {
    table_text
  } else if !plain_text.is_empty() {
    plain_text
  } else if object.metafile is Some(file) {
    file.text()
  } else {
    ""
  }
  let combined_text = if !child_texts.is_empty() {
    if own_text.is_empty() {
      child_texts.join("\n")
    } else {
      own_text + "\n" + child_texts.join("\n")
    }
  } else {
    own_text
  }
  let kind = if object.media is Some(_) { "media" } else { object.kind }
  let unknown = extract_unknown_record(
    object, slide_part, slide_index, object_path,
  )
  if unknown is Some(record) {
    unknown_records.push(record)
  }
  let fields : Map[String, Json] = {
    "id": Json(object.id),
    "kind": Json(kind),
    "name": Json(object.name),
    "objectPath": Json(object_path),
    "source": Json(source_kind),
    "sourcePart": Json(object.source.tree.part),
    "zOrder": Json(z_order),
    "hidden": Json(object.hidden),
    "transform": nullable_json(object.geometry),
    "text": Json(combined_text),
    "paragraphs": Json::array(paragraphs_json),
    "resources": Json::array(extract_resources_json(object)),
    "location": make_pptx_anchor(slide_part, slide_index, object_path),
  }
  let ph = placeholder(object.source) catch { _ => None }
  if ph is Some((ph_type, ph_idx)) {
    fields["placeholder"] = { "type": ph_type, "idx": ph_idx }
  }
  if table_json is Some(tbl) {
    fields["table"] = tbl
  }
  if object.image is Some(key) {
    fields["image"] = {
      "key": Json(key),
      "crop": Json(object.crop),
      "insets": Json(object.insets),
      "opacity": Json(object.opacity),
      "mode": Json(if object.tile is Some(_) { "tile" } else { "stretch" }),
    }
  } else if object.metafile is Some(file) {
    fields["image"] = {
      "key": Json(file.identity),
      "metafile": Json(true),
      "text": Json(file.text()),
    }
  }
  if object.chart is Some(chart) {
    fields["chart"] = {
      "part": Json(chart.part),
      "workbook": Json(chart.workbook),
      "data": chart.data.query(),
    }
  }
  if object.media is Some(_) {
    fields["media"] = object.media_query()
  }
  if !children_json.is_empty() || kind == "group" || kind == "diagram" {
    fields["children"] = Json::array(children_json)
  }
  if unknown is Some(record) {
    fields["unknown"] = record
  }
  (Json::object(fields), combined_text)
}

///|
fn Session::extract_slide_notes_json(
  self : Session,
  slide_part : String,
  slide_index : Int32,
) -> (Json?, String) raise @failure.Failure {
  let (has_notes, text, notes_part, gap) = self.inspect_slide_notes(slide_part)
  if !has_notes && text.is_empty() && gap is None {
    return (None, "")
  }
  let paragraphs_json : Array[Json] = []
  let mut cursor = 0
  if !text.is_empty() {
    let lines = text.split("\n").to_array()
    for i, line_view in lines {
      if i > 0 {
        cursor += 1
      }
      let line = line_view.to_owned()
      let start = cursor
      let end = start + line.length()
      cursor = end
      paragraphs_json.push({
        "text": Json(line),
        "startUtf16": Json(start),
        "endUtf16": Json(end),
        "location": make_pptx_anchor(
          slide_part,
          slide_index,
          "notes",
          start_utf16=Some(start),
          end_utf16=Some(end),
        ),
      })
    }
  }
  let fields : Map[String, Json] = {
    "part": nullable_json(notes_part),
    "text": Json(text),
    "paragraphs": Json::array(paragraphs_json),
    "location": make_pptx_anchor(slide_part, slide_index, "notes"),
  }
  if gap is Some(msg) {
    fields["gap"] = Json(msg)
  }
  (Some(Json::object(fields)), text)
}

///|
fn Session::extract_slide_block(
  self : Session,
  slide : Slide,
  slide_index : Int32,
  include_hidden : Bool,
  include_notes : Bool,
  include_master : Bool,
  seen_master_parts : Set[String],
) -> (Json, Array[String]) raise @failure.Failure {
  let paths = slide_object_paths(slide)
  let included_objects : Array[(Int32, Object)] = []
  let newly_seen_parts : Array[String] = []
  let deduplicated_parts : Array[String] = []
  for z_order, obj in slide.objects {
    if obj.hidden && !include_hidden {
      continue
    }
    let src_part = obj.source.tree.part
    if src_part != slide.tree.part {
      if !include_master {
        continue
      }
      if seen_master_parts.contains(src_part) {
        if !deduplicated_parts.contains(src_part) {
          deduplicated_parts.push(src_part)
        }
        continue
      }
      if !newly_seen_parts.contains(src_part) {
        newly_seen_parts.push(src_part)
      }
    }
    included_objects.push((z_order, obj))
  }
  let included_ids : Set[String] = Set([])
  for entry in included_objects {
    included_ids.insert(entry.1.id)
  }
  let children_by_parent : Map[String, Array[(Int32, Object)]] = Map([])
  let top_level : Array[(Int32, Object)] = []
  for entry in included_objects {
    let (_, obj) = entry
    if obj.parent.is_empty() || !included_ids.contains(obj.parent) {
      top_level.push(entry)
    } else {
      children_by_parent.get_or_init(obj.parent, () => []).push(entry)
    }
  }
  let objects_json : Array[Json] = []
  let unknown_records : Array[Json] = []
  let text_parts : Array[String] = []
  for entry in top_level {
    let (z_order, obj) = entry
    let (obj_json, obj_text) = extract_object_node(
      slide, slide_index, obj, z_order, paths, children_by_parent, unknown_records,
    )
    objects_json.push(obj_json)
    if !obj_text.is_empty() {
      text_parts.push(obj_text)
    }
  }
  let (notes_json, notes_text) = if include_notes {
    self.extract_slide_notes_json(slide.tree.part, slide_index)
  } else {
    (None, "")
  }
  if !notes_text.is_empty() {
    text_parts.push(notes_text)
  }
  let block : Json = {
    "kind": "slide",
    "slideIndex": slide_index,
    "slidePart": slide.tree.part,
    "hidden": slide.hidden,
    "text": text_parts.join("\n"),
    "objects": Json::array(objects_json),
    "notes": nullable_json(notes_json),
    "deduplicatedSources": Json::array(deduplicated_parts.map(p => Json(p))),
    "unknownObjects": Json::array(unknown_records),
    "location": make_pptx_anchor(slide.tree.part, slide_index, ""),
  }
  (block, newly_seen_parts)
}

///|
/// Traverses permitted slides in presentation order without activating slides,
/// changing selection, or playing media, returning bounded structured blocks.
pub fn Session::extract_blocks(
  self : Session,
  start_slide~ : Int32 = 1,
  limit~ : Int32 = 64,
  max_bytes~ : Int32 = 1_048_576,
  include_hidden~ : Bool = false,
  include_notes~ : Bool = false,
  include_master~ : Bool = false,
) -> Json raise @failure.Failure {
  self.check()
  guard limit >= 1 && limit <= ExtractLimitMax else {
    @failure.reject(
      "invalid-operation",
      "Extract limit must be between 1 and \{ExtractLimitMax}",
    )
  }
  guard max_bytes >= 1 && max_bytes <= ExtractMaxBytes else {
    @failure.reject(
      "invalid-operation",
      "Extract max_bytes must be between 1 and \{ExtractMaxBytes}",
    )
  }
  let slide_count = self.slides.length()
  guard start_slide >= 1 && start_slide <= slide_count else {
    @failure.reject(
      "invalid-slide",
      "start_slide \{start_slide} outside 1..\{slide_count}",
    )
  }
  let blocks : Array[Json] = []
  let seen_master_parts : Set[String] = Set([])
  // A-17: Pre-populate master/layout parts owned by earlier included slides so
  // deduplication is deterministic across any startSlide / batchSize split.
  if include_master {
    for prev_idx in 0..<(start_slide - 1) {
      let prev_slide = self.slides[prev_idx]
      if prev_slide.hidden && !include_hidden {
        continue
      }
      for obj in prev_slide.objects {
        if obj.hidden && !include_hidden {
          continue
        }
        let src_part = obj.source.tree.part
        if src_part != prev_slide.tree.part {
          seen_master_parts.insert(src_part)
        }
      }
    }
  }
  let envelope_reserve = 160
  let mut total_bytes = envelope_reserve
  let mut next_slide : Int32? = None
  let mut truncated = false
  let mut end_reason = "complete"
  for index in (start_slide - 1)..<slide_count {
    let slide = self.slides[index]
    if slide.hidden && !include_hidden {
      continue
    }
    let slide_1based = index + 1
    if blocks.length() >= limit {
      next_slide = Some(slide_1based)
      truncated = true
      end_reason = "limit"
      break
    }
    let (block, newly_seen_parts) = self.extract_slide_block(
      slide, slide_1based, include_hidden, include_notes, include_master, seen_master_parts,
    )
    let encoded_bytes = @utf8.encode(block.stringify()).length() + 1
    if total_bytes + encoded_bytes > max_bytes {
      if blocks.is_empty() {
        @failure.reject(
          "limit-exceeded",
          "Slide block exceeds max_bytes budget",
          part=slide.tree.part,
        )
      }
      next_slide = Some(slide_1based)
      truncated = true
      end_reason = "max-bytes"
      break
    }
    for part in newly_seen_parts {
      seen_master_parts.insert(part)
    }
    blocks.push(block)
    total_bytes += encoded_bytes
  }
  {
    "blocks": Json::array(blocks),
    "nextSlide": nullable_json(next_slide),
    "done": next_slide is None,
    "truncated": truncated,
    "endReason": end_reason,
    "revision": self.revision,
  }
}

///|
fn literal_excerpt(value : String, start : Int32, end : Int32) -> String {
  let boundaries = @layout.grapheme_boundaries(value)
  let a = match boundaries.binary_search((start - 16).max(0)) {
    Ok(i) | Err(i) => i
  }
  let b = match
    boundaries.binary_search((boundaries[a] + 80).min(value.length())) {
    Ok(i) => i
    Err(i) => i - 1
  }
  let clamped_a = a.min(boundaries.length() - 1).max(0)
  let clamped_b = b.max(clamped_a).min(boundaries.length() - 1)
  ignore(end)
  value[boundaries[clamped_a]:boundaries[clamped_b]].to_owned()
}

///|
/// Literal search across the same slide/object/notes stream without cross-slide
/// or cross-object false hits and without mutating presentation state.
pub fn Session::search_structured(
  self : Session,
  query : String,
  match_case~ : Bool = false,
  limit~ : Int32 = 50,
  include_hidden~ : Bool = false,
  include_notes~ : Bool = false,
) -> Json raise @failure.Failure {
  self.check()
  guard limit >= 1 && limit <= SearchMatchLimit else {
    @failure.reject(
      "invalid-operation",
      "Search limit must be between 1 and \{SearchMatchLimit}",
    )
  }
  guard !query.is_empty() &&
    query.length() <= TextFrameUnits &&
    @xml.valid_text(query) else {
    @failure.reject("invalid-operation", "Search query is invalid or excessive")
  }
  let pattern = @layout.LiteralPattern::new(query, match_case~)
  let hits : Array[Json] = []
  let mut truncated = false
  let mut end_reason = "complete"
  let mut scanned = 0
  for index, slide in self.slides {
    if slide.hidden && !include_hidden {
      continue
    }
    let slide_1based = index + 1
    let paths = slide_object_paths(slide)
    for object in slide.objects {
      if (object.hidden && !include_hidden) ||
        object.source.tree.part != slide.tree.part ||
        (object.paragraphs.is_empty() && object.table is None) {
        continue
      }
      let object_path = paths.get(object.id).unwrap_or(object.id)
      let segments = object.search_texts()
      for segment in segments {
        let (value, offset) = segment
        if value.is_empty() {
          continue
        }
        scanned += value.length()
        guard scanned <= 2_097_152 else {
          @failure.reject("limit-exceeded", "Search text budget exceeded")
        }
        for match_range in pattern.matches(value) {
          if hits.length() >= limit {
            truncated = true
            end_reason = "limit"
            break
          }
          let (start, end) = match_range
          let start_utf16 = offset + start
          let end_utf16 = offset + end
          hits.push({
            "kind": Json(
              if object.table is Some(_) {
                "table"
              } else {
                object.kind
              },
            ),
            "slideIndex": Json(slide_1based),
            "slidePart": Json(slide.tree.part),
            "objectPath": Json(object_path),
            "objectId": Json(object.id),
            "startUtf16": Json(start_utf16),
            "endUtf16": Json(end_utf16),
            "match": Json(value[start:end].to_owned()),
            "excerpt": Json(literal_excerpt(value, start, end)),
            "location": make_pptx_anchor(
              slide.tree.part,
              slide_1based,
              object_path,
              start_utf16=Some(start_utf16),
              end_utf16=Some(end_utf16),
            ),
          })
        }
        if truncated {
          break
        }
      }
      if truncated {
        break
      }
    }
    if truncated {
      break
    }
    if include_notes {
      let (has_notes, notes_text, notes_part, _) = self.inspect_slide_notes(
        slide.tree.part,
      )
      if has_notes && !notes_text.is_empty() {
        scanned += notes_text.length()
        guard scanned <= 2_097_152 else {
          @failure.reject("limit-exceeded", "Search text budget exceeded")
        }
        for match_range in pattern.matches(notes_text) {
          if hits.length() >= limit {
            truncated = true
            end_reason = "limit"
            break
          }
          let (start, end) = match_range
          hits.push({
            "kind": Json("notes"),
            "slideIndex": Json(slide_1based),
            "slidePart": Json(slide.tree.part),
            "objectPath": Json("notes"),
            "objectId": nullable_json(notes_part),
            "startUtf16": Json(start),
            "endUtf16": Json(end),
            "match": Json(notes_text[start:end].to_owned()),
            "excerpt": Json(literal_excerpt(notes_text, start, end)),
            "location": make_pptx_anchor(
              slide.tree.part,
              slide_1based,
              "notes",
              start_utf16=Some(start),
              end_utf16=Some(end),
            ),
          })
        }
        if truncated {
          break
        }
      }
    }
  }
  {
    "hits": Json::array(hits),
    "truncated": truncated,
    "endReason": end_reason,
    "revision": self.revision,
  }
}
