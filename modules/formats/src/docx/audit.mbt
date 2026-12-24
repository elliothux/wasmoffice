///|
fn docx_extract_ref_target(instr : String) -> String? {
  let trimmed = instr.trim().to_owned()
  let upper = trimmed.to_upper()
  let rest = if upper.has_prefix("PAGEREF ") {
    trimmed[8:].trim().to_owned()
  } else if upper.has_prefix("REF ") {
    trimmed[4:].trim().to_owned()
  } else {
    return None
  }
  let parts = rest.split(" ").to_array()
  if parts.is_empty() {
    None
  } else {
    let token = parts[0].trim().to_owned()
    if token.is_empty() || token.has_prefix("\\") {
      None
    } else {
      Some(token)
    }
  }
}

///|
/// Deterministic, model-free, raster-free DOCX audit checking broken bookmarks,
/// dirty/un-updated fields, heading level jumps, and pending tracked revisions.
pub fn Session::audit(
  self : Session,
  revision : Int32,
  max_findings~ : Int32 = 256,
  max_objects~ : Int32 = 8192,
  max_bytes~ : Int32 = 524288,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  let finding_limit = max_findings.max(1).min(1024)
  let object_limit = max_objects.max(1).min(65536)
  let byte_limit = max_bytes.max(512).min(1048576)
  let tree = WordTree::new(self.document())
  let body = tree.child(0, "body").unwrap()
  let styles = self.styles([])
  let bookmark_names : Set[String] = Set([])
  for bm in tree.bookmark_catalog() {
    bookmark_names.insert(bm.name)
  }

  let raw : Array[(Int32, String, String, Json)] = []
  let mut scanned = 0
  let mut truncated = false
  let mut prev_heading : Int32? = None

  let push_finding = (
    block_idx : Int32,
    code : String,
    severity : String,
    classification : String,
    reason : String,
    evidence : Json,
  ) => {
    let obj_id = "\{self.main}#\{block_idx}"
    let loc : Json = {
      "protocolVersion": Json(1),
      "format": Json("docx"),
      "revision": Json(self.revision),
      "part": Json(self.main),
      "blockIndex": Json(block_idx),
      "startUtf16": Json(0),
      "endUtf16": Json(0),
    }
    let f : Json = {
      "id": Json("docx:\{self.main}:\{block_idx}:\{code}"),
      "code": Json(code),
      "severity": Json(severity),
      "classification": Json(classification),
      "objectId": Json(obj_id),
      "location": loc,
      "unit": Json("utf16"),
      "reason": Json(reason),
      "evidence": evidence,
      "hiddenTainted": Json(false),
      "taintedSources": Json::array([]),
    }
    raw.push((block_idx, obj_id, code, f))
  }

  let mut block_idx = 0
  for child_id in tree.children.get(body).unwrap_or([]) {
    if scanned >= object_limit {
      truncated = true
      break
    }
    let node = tree.nodes[child_id]
    if node.uri != word_uri || (node.name != "p" && node.name != "tbl") {
      continue
    }
    scanned += 1
    // 1. Heading level jumps.
    if node.name == "p" {
      let level = styles.outline_level(tree, child_id) catch { _ => None }
      if level is Some(lv) {
        let cur = lv + 1
        if prev_heading is Some(prev) && cur > prev + 1 {
          push_finding(
            block_idx,
            "heading-level-jump",
            "warning",
            "definite-error",
            "Heading jumps from level \{prev} to level \{cur}",
            { "previousLevel": Json(prev), "currentLevel": Json(cur) },
          )
        }
        prev_heading = Some(cur)
      }
    }

    // 2. Fields, broken bookmark cross-refs, and pending tracked revisions.
    let mut saw_dirty_field = false
    let mut saw_broken_ref : String? = None
    let mut rev_count = 0
    for desc in tree.descendants(child_id) {
      let d = tree.nodes[desc]
      if d.uri != word_uri {
        continue
      }
      if d.name == "fldChar" &&
        d.attribute("dirty", uri=word_uri) is Some("true" | "1") {
        saw_dirty_field = true
      }
      if d.name == "fldSimple" {
        if d.attribute("dirty", uri=word_uri) is Some("true" | "1") {
          saw_dirty_field = true
        }
        if d.attribute("instr", uri=word_uri) is Some(instr) &&
          docx_extract_ref_target(instr) is Some(target) &&
          !bookmark_names.contains(target) {
          saw_broken_ref = Some(target)
        }
      }
      if d.name == "instrText" {
        let instr = inline_text(d)
        if docx_extract_ref_target(instr) is Some(target) &&
          !bookmark_names.contains(target) {
          saw_broken_ref = Some(target)
        }
      }
      if d.name == "hyperlink" {
        if d.attribute("anchor", uri=word_uri) is Some(anchor) &&
          !anchor.is_empty() &&
          !bookmark_names.contains(anchor) {
          saw_broken_ref = Some(anchor)
        }
      }
      if ["ins", "del", "rPrChange", "pPrChange"].contains(d.name) {
        rev_count += 1
      }
    }
    if saw_broken_ref is Some(target) {
      push_finding(
        block_idx,
        "broken-bookmark",
        "error",
        "definite-error",
        "Cross-reference or internal link targets missing bookmark: \{target}",
        { "target": Json(target) },
      )
    }
    if saw_dirty_field {
      push_finding(
        block_idx,
        "stale-field",
        "warning",
        "definite-error",
        "Field is marked dirty and has not been updated",
        { "dirty": Json(true) },
      )
    }
    if rev_count > 0 {
      push_finding(
        block_idx,
        "pending-revision",
        "info",
        "uncomputable",
        "Block contains \{rev_count} pending tracked revision(s) awaiting review",
        { "count": Json(rev_count) },
      )
    }
    block_idx += 1
  }

  raw.sort_by((a, b) => {
    let c0 = a.0.compare(b.0)
    if c0 != 0 {
      return c0
    }
    let c1 = a.1.compare(b.1)
    if c1 != 0 {
      return c1
    }
    a.2.compare(b.2)
  })
  let findings : Array[Json] = []
  let mut bytes_used = 0
  for item in raw {
    let len = @utf8.encode(item.3.stringify()).length()
    if findings.length() >= finding_limit ||
      (!findings.is_empty() && bytes_used + len > byte_limit) {
      truncated = true
      break
    }
    findings.push(item.3)
    bytes_used += len
  }
  {
    "revision": Json(self.revision),
    "unit": Json("utf16"),
    "findings": Json::array(findings),
    "truncated": Json(truncated),
    "scannedObjects": Json(scanned),
  }
}
