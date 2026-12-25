///|
fn pdf_resolve_page_1based(
  session : PdfSession,
  page : Int32?,
  page_id : String?,
) -> Int32 raise @failure.Failure {
  if page_id is Some(pid) && !pid.is_empty() {
    for idx, p in session.pages {
      if p.id == pid {
        return idx + 1
      }
    }
    @failure.reject("not-found", "PDF page not found: \{pid}")
  }
  if page is Some(num) {
    let one_based = if num >= 1 && num <= session.pages.length() {
      num
    } else if num == 0 && !session.pages.is_empty() {
      1
    } else {
      @failure.reject("not-found", "PDF page out of range: \{num}")
    }
    return one_based
  }
  guard !session.pages.is_empty() else {
    @failure.reject("not-found", "PDF has no pages")
  }
  1
}

///|
/// Returns a compact PDF outline without modifying active page or selection.
pub fn PdfSession::outline(
  self : PdfSession,
  revision : Int32,
  max_entries~ : Int32 = 256,
) -> Json raise @failure.Failure {
  self.check(revision)
  let cap = max_entries.max(1).min(512)
  let can_extract = self.can_extract_content()
  let entries : Array[Json] = []
  for idx, p in self.pages {
    if entries.length() < cap {
      entries.push({
        "kind": Json("page"),
        "index": Json(idx),
        "page": Json(idx + 1),
        "id": Json(p.id),
        "width": Json(p.width),
        "height": Json(p.height),
        "rotate": Json(p.rotate),
      })
    }
  }
  {
    "format": Json("pdf"),
    "revision": Json(self.revision),
    "contentRevision": Json(self.revision),
    "entries": Json::array(entries),
    "counts": {
      "pages": Json(self.pages.length()),
      "truncated": Json(entries.length() < self.pages.length()),
    },
    "hiddenSummary": {
      "extractable": Json(can_extract),
      "hiddenPageCount": Json(0),
    },
  }
}

///|
/// Reads a bounded, versioned PDF page scope reusing P28 block extraction.
pub fn PdfSession::read_scope(
  self : PdfSession,
  revision : Int32,
  page~ : Int32? = None,
  page_id~ : String? = None,
  max_objects~ : Int32 = 64,
  max_bytes~ : Int32 = 262144,
  cursor~ : String? = None,
) -> Json raise @failure.Failure {
  self.check(revision)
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
  let p_1based = pdf_resolve_page_1based(self, page, page_id)
  let data = self.extract_page_blocks_data(p_1based, false)
  let items : Array[Json] = []
  let mut bytes_used = 0
  let mut next_cursor : Json = Json::null()
  let mut truncated = false
  let mut idx = start_offset
  while idx < data.blocks.length() {
    let blk = data.blocks[idx]
    let item : Json = {
      "objectId": Json("\{data.pageId}#\{blk.id}"),
      "kind": Json(blk.kind),
      "location": {
        "protocolVersion": Json(1),
        "format": Json("pdf"),
        "revision": Json(self.revision),
        "page": Json(p_1based),
        "pageId": Json(data.pageId),
        "blockId": Json(blk.id),
        "quad": ToJson::to_json(blk.quad),
      },
      "unit": Json("pdf-pt"),
      "hidden": Json(false),
      "hiddenTainted": Json(false),
      "taintedSources": Json::array([]),
      "effectiveStyles": Json::array([]),
      "content": {
        "text": Json(blk.text),
        "lineCount": Json(blk.lines.length()),
        "rotation": Json(data.rotation),
      },
      "notes": Json::array([]),
      "media": Json::array([]),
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
    "unit": Json("pdf-pt"),
    "items": Json::array(items),
    "nextCursor": next_cursor,
    "truncated": Json(truncated),
    "bytesUsed": Json(bytes_used),
  }
}
