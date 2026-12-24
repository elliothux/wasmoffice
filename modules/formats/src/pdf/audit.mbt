///|
/// Deterministic, read-only PDF audit reporting extractability and scanned/no-text pages.
/// Never emits write `suggestedBatch` entries.
pub fn PdfSession::audit(
  self : PdfSession,
  revision : Int32,
  page~ : Int32? = None,
  max_findings~ : Int32 = 256,
  max_objects~ : Int32 = 256,
  max_bytes~ : Int32 = 524288,
) -> Json raise @failure.Failure {
  self.check(revision)
  let finding_limit = max_findings.max(1).min(1024)
  let object_limit = max_objects.max(1).min(2048)
  let byte_limit = max_bytes.max(512).min(1048576)
  let page_indices : Array[Int32] = match page {
    Some(num) => [pdf_resolve_page_1based(self, Some(num), None) - 1]
    None => {
      let all : Array[Int32] = []
      for i in 0..<self.pages.length() {
        all.push(i)
      }
      all
    }
  }

  let findings : Array[Json] = []
  let mut scanned = 0
  let mut bytes_used = 0
  let mut truncated = false
  let can_extract = self.can_extract_content()

  let push_f = (f : Json) => {
    let len = @utf8.encode(f.stringify()).length()
    if findings.length() >= finding_limit ||
      (!findings.is_empty() && bytes_used + len > byte_limit) {
      truncated = true
      return
    }
    findings.push(f)
    bytes_used += len
  }

  if !can_extract {
    push_f({
      "id": Json("pdf:document:extract-restricted"),
      "code": Json("extraction-restricted"),
      "severity": Json("warning"),
      "classification": Json("uncomputable"),
      "objectId": Json("document"),
      "location": {
        "protocolVersion": Json(1),
        "format": Json("pdf"),
        "revision": Json(self.revision),
        "page": Json(1),
      },
      "unit": Json("pdf-pt"),
      "reason": Json("PDF security permissions restrict text extraction"),
      "evidence": { "canExtract": Json(false) },
      "hiddenTainted": Json(false),
      "taintedSources": Json::array([]),
    })
  } else {
    for p_idx in page_indices {
      if scanned >= object_limit || truncated {
        truncated = true
        break
      }
      scanned += 1
      let p = self.pages[p_idx]
      let p_1based = p_idx + 1
      let data = self.extract_page_blocks_data(p_1based, false)
      if data.blocks.is_empty() {
        push_f({
          "id": Json("pdf:\{p.id}:no-text"),
          "code": Json("no-extractable-text"),
          "severity": Json("info"),
          "classification": Json("uncomputable"),
          "objectId": Json(p.id),
          "location": {
            "protocolVersion": Json(1),
            "format": Json("pdf"),
            "revision": Json(self.revision),
            "page": Json(p_1based),
            "pageId": Json(p.id),
          },
          "unit": Json("pdf-pt"),
          "reason": Json(
            data.reason.unwrap_or(
              "Page contains no extractable text (possibly scanned image)",
            ),
          ),
          "evidence": {
            "width": Json(p.width),
            "height": Json(p.height),
            "rotate": Json(p.rotate),
          },
          "hiddenTainted": Json(false),
          "taintedSources": Json::array([]),
        })
      }
    }
  }
  {
    "revision": Json(self.revision),
    "unit": Json("pdf-pt"),
    "findings": Json::array(findings),
    "truncated": Json(truncated),
    "scannedObjects": Json(scanned),
  }
}
