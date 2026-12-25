///|
fn pptx_resolve_slide_index(
  session : Session,
  slide_id : String?,
  slide_index : Int32?,
) -> Int32 raise @failure.Failure {
  if slide_id is Some(sel) && !sel.is_empty() {
    for idx, slide in session.slides {
      if slide.tree.part == sel {
        return idx
      }
    }
    @failure.reject("not-found", "Slide not found: \{sel}")
  }
  if slide_index is Some(idx) {
    guard idx >= 0 && idx < session.slides.length() else {
      @failure.reject("not-found", "Slide index out of range: \{idx}")
    }
    return idx
  }
  for idx, slide in session.slides {
    if slide.tree.part == session.selection.slide {
      return idx
    }
  }
  guard !session.slides.is_empty() else {
    @failure.reject("not-found", "Presentation has no slides")
  }
  0
}

///|
fn pptx_style_sources(slide : Slide, obj : Object) -> Array[Json] {
  let origin = object_inheritance_source(slide, obj)
  let src = if origin == "slide" { "direct" } else { origin }
  let out : Array[Json] = []
  if !obj.fill.is_empty() {
    out.push({
      "property": Json("fill"),
      "value": Json(obj.fill),
      "source": Json(src),
    })
  }
  if !obj.stroke.is_empty() {
    out.push({
      "property": Json("stroke"),
      "value": Json(obj.stroke),
      "source": Json(src),
    })
  }
  if obj.paragraphs.iter().find_first(p => !p.runs.is_empty()) is Some(p) {
    let style = p.runs[0].style()
    out.push({
      "property": Json("font"),
      "value": Json(style.font),
      "source": Json(src),
    })
    out.push({
      "property": Json("size"),
      "value": Json(style.size),
      "source": Json(src),
    })
    out.push({
      "property": Json("color"),
      "value": Json(style.color),
      "source": Json(src),
    })
  }
  out
}

///|
/// Returns a compact presentation outline without changing active slide or selection.
pub fn Session::outline(
  self : Session,
  revision : Int32,
  max_entries~ : Int32 = 256,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  let cap = max_entries.max(1).min(512)
  let entries : Array[Json] = []
  let hidden_slides : Array[String] = []
  let mut total_objects = 0
  for idx, slide in self.slides {
    if slide.hidden {
      hidden_slides.push(slide.tree.part)
    }
    total_objects += slide.objects.length()
    if entries.length() < cap {
      entries.push({
        "kind": Json("slide"),
        "index": Json(idx),
        "id": Json(slide.tree.part),
        "part": Json(slide.tree.part),
        "hidden": Json(slide.hidden),
        "objectCount": Json(slide.objects.length()),
      })
    }
  }
  {
    "format": Json("pptx"),
    "revision": Json(self.revision),
    "contentRevision": Json(self.content_revision),
    "entries": Json::array(entries),
    "counts": {
      "slides": Json(self.slides.length()),
      "objects": Json(total_objects),
      "width": Json(self.width),
      "height": Json(self.height),
      "truncated": Json(entries.length() < self.slides.length()),
    },
    "hiddenSummary": {
      "hiddenSlides": Json::array(hidden_slides.map(Json::string)),
      "hiddenSlideCount": Json(hidden_slides.length()),
    },
  }
}

///|
/// Reads a bounded, versioned scope of PPTX objects and notes with inheritance provenance.
pub fn Session::read_scope(
  self : Session,
  revision : Int32,
  slide_id~ : String? = None,
  slide_index~ : Int32? = None,
  object_id~ : String? = None,
  use_selection~ : Bool = false,
  include_hidden~ : Bool = true,
  max_objects~ : Int32 = 64,
  max_bytes~ : Int32 = 262144,
  cursor~ : String? = None,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  let obj_limit = max_objects.max(1).min(256)
  let byte_limit = max_bytes.max(256).min(1048576)
  let start_offset = match cursor {
    None | Some("") => 0
    Some(raw) => {
      let parsed = @string.parse_int(raw[:]) catch {
        _ => @failure.reject("invalid-operation", "Invalid scope cursor")
      }
      guard parsed >= 0 else {
        @failure.reject("invalid-operation", "Invalid scope cursor")
      }
      parsed
    }
  }
  let s_idx = pptx_resolve_slide_index(self, slide_id, slide_index)
  let slide = self.slides[s_idx]
  if slide.hidden && !include_hidden {
    return {
      "revision": Json(self.revision),
      "unit": Json("pt"),
      "items": Json::array([]),
      "nextCursor": Json::null(),
      "truncated": Json(false),
      "bytesUsed": Json(0),
    }
  }
  let paths = slide_object_paths(slide)
  let targets : Array[Object] = []
  if object_id is Some(oid) && !oid.is_empty() {
    match slide.objects.iter().find_first(o => o.id == oid) {
      Some(obj) => targets.push(obj)
      None => @failure.reject("not-found", "Object not found on slide: \{oid}")
    }
  } else if use_selection && !self.selection.objects.is_empty() {
    for obj in slide.objects {
      if self.selection.objects.contains(obj.id) {
        targets.push(obj)
      }
    }
  } else {
    for obj in slide.objects {
      targets.push(obj)
    }
  }

  let (notes_opt, notes_part) = self.extract_slide_notes_json(
    slide.tree.part,
    s_idx,
  ) catch {
    _ => (None, "")
  }
  let notes_arr : Array[Json] = match notes_opt {
    Some(n) => [n]
    None => []
  }

  let items : Array[Json] = []
  let mut bytes_used = 0
  let mut next_cursor : Json = Json::null()
  let mut truncated = false
  let mut idx = start_offset
  while idx < targets.length() {
    let obj = targets[idx]
    let hidden = slide.hidden || obj.hidden
    if hidden && !include_hidden {
      idx += 1
      continue
    }
    let path = paths.get(obj.id).unwrap_or(obj.id)
    let media : Array[Json] = []
    if obj.image is Some(key) {
      media.push({
        "kind": Json("image"),
        "mediaKey": Json(key),
        "hidden": Json(hidden),
      })
    }
    if obj.media is Some(m) {
      media.push({
        "kind": Json("media"),
        "mediaKey": Json(m.key),
        "hidden": Json(hidden),
      })
    }
    let bounds : Json = match obj.geometry {
      Some(g) =>
        {
          "x": Json(g.x),
          "y": Json(g.y),
          "width": Json(g.width),
          "height": Json(g.height),
          "rotation": Json(g.rotation),
        }
      None => Json::null()
    }
    let item : Json = {
      "objectId": Json(obj.id),
      "kind": Json(obj.kind),
      "location": {
        "protocolVersion": Json(1),
        "format": Json("pptx"),
        "revision": Json(self.revision),
        "slidePart": Json(slide.tree.part),
        "slideIndex": Json(s_idx),
        "objectId": Json(obj.id),
        "objectPath": Json(path),
      },
      "unit": Json("pt"),
      "hidden": Json(hidden),
      "hiddenTainted": Json(hidden),
      "taintedSources": if hidden {
        Json::array([Json("\{slide.tree.part}#\{obj.id}")])
      } else {
        Json::array([])
      },
      "effectiveStyles": Json::array(pptx_style_sources(slide, obj)),
      "content": {
        "name": Json(obj.name),
        "text": Json(obj.text()),
        "bounds": bounds,
        "inheritance": Json(object_inheritance_source(slide, obj)),
        "notesPart": Json(notes_part),
      },
      "notes": if idx == 0 {
        Json::array(notes_arr)
      } else {
        Json::array([])
      },
      "media": Json::array(media),
    }
    let encoded_len = @utf8.encode(item.stringify()).length()
    if items.length() >= obj_limit ||
      (!items.is_empty() && bytes_used + encoded_len > byte_limit) {
      truncated = true
      next_cursor = Json(idx.to_string())
      break
    }
    items.push(item)
    bytes_used += encoded_len
    idx += 1
  }
  {
    "revision": Json(self.revision),
    "unit": Json("pt"),
    "items": Json::array(items),
    "nextCursor": next_cursor,
    "truncated": Json(truncated),
    "bytesUsed": Json(bytes_used),
  }
}
