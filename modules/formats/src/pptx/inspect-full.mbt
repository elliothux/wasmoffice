///|
const InspectDiagnosticLimit : Int32 = 128

///|
fn Session::inspect_slide_notes(
  self : Session,
  slide_part : String,
) -> (Bool, String, String?, String?) raise @failure.Failure {
  try {
    match self.read_notes(slide_part) {
      Some(notes) =>
        (!notes.text.is_empty(), notes.text, Some(notes.tree.part), None)
      None => (false, "", None, None)
    }
  } catch {
    @failure.Failure(code="source-range-required", ..) as err => raise err
    @failure.Failure(message~, ..) => {
      let mut part : String? = None
      let mut extracted = ""
      try {
        let links = self.relationships()
        if links
          .iter()
          .find_first(link => {
            !link.external &&
            link.owner == slide_part &&
            link.kind == relationship_uri + "/notesSlide"
          })
          is Some(link) {
          part = Some(link.target)
          let doc = self.part_document(link.target)
          let tree = Tree::new(link.target, doc)
          ignore(tree.root("notes"))
          let shapes = shape_tree(tree)
          let bodies = tree
            .all(shapes.id, "sp", uri=presentation_uri)
            .filter(node => {
              (placeholder({ tree, node, }) catch { _ => None })
              .map(ph => ph.0 == "body")
              .unwrap_or(false)
            })
          let lines : Array[String] = []
          for sp in bodies {
            let tx_body = tree.one(sp.id, "txBody", uri=presentation_uri) catch {
              _ => None
            }
            if tx_body is Some(body) {
              for p in tree.all(body.id, "p") {
                let line = StringBuilder()
                for atom in tree.children.get(p.id).unwrap_or([]) {
                  if atom.uri == drawing_uri && atom.name == "br" {
                    line.write_string("\u2028")
                  } else if atom.uri == drawing_uri &&
                    ["r", "fld"].contains(atom.name) {
                    let text_node = tree.one(atom.id, "t") catch { _ => None }
                    if text_node is Some(t) {
                      line.write_string(t.text)
                    }
                  }
                }
                lines.push(line.to_string())
              }
            }
          }
          extracted = lines.join("\n")
        }
      } catch {
        @failure.Failure(code="source-range-required", ..) as err => raise err
        _ => ()
      }
      (true, extracted, part, Some(message))
    }
  }
}

///|
fn inspect_capability(
  action : String,
  status : String,
  reason : String,
  scope : String,
  required_resources : Array[String],
) -> Json {
  {
    "action": action,
    "status": status,
    "reason": reason,
    "scope": scope,
    "requiredResources": Json::array(required_resources.map(r => Json(r))),
  }
}

///|
fn inspect_diagnostic_entry(
  code : String,
  part : String,
  object_id : String,
  message : String,
  suggested_action : String,
  approximation : Bool,
) -> Json {
  {
    "code": code,
    "part": part,
    "object": object_id,
    "message": message,
    "suggestedAction": suggested_action,
    "approximation": approximation,
  }
}

///|
const DocPropsCoreRel : String = "http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties"

///|
const DocPropsExtRel : String = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/extended-properties"

///|
const DocPropsDcUri : String = "http://purl.org/dc/elements/1.1/"

///|
const DocPropsDcTermsUri : String = "http://purl.org/dc/terms/"

///|
const DocPropsCpUri : String = "http://schemas.openxmlformats.org/package/2006/metadata/core-properties"

///|
fn empty_pptx_doc_props_metadata() -> Json {
  {
    "title": Json::null(),
    "author": Json::null(),
    "subject": Json::null(),
    "description": Json::null(),
    "keywords": Json::null(),
    "lastModifiedBy": Json::null(),
    "created": Json::null(),
    "modified": Json::null(),
    "category": Json::null(),
    "contentStatus": Json::null(),
    "language": Json::null(),
    "application": Json::null(),
    "appVersion": Json::null(),
    "company": Json::null(),
    "manager": Json::null(),
    "template": Json::null(),
    "sources": Json::array([]),
  }
}

///|
const QuickMaxMetadataInflateBytes : Int64 = 262_144L

///|
const QuickMaxReadBytes : Int64 = 1_048_576L

///|
fn Session::collect_doc_props_metadata(
  self : Session,
  push_diagnostic : (String, String, String, String, String, Bool) -> Unit,
  inflate_limit : Int64?,
  read_limit : Int64?,
) -> (Json, Int64, Array[String]) raise @failure.Failure {
  let mut inflated_bytes = 0L
  let mut read_bytes = 0L
  let missing : Array[String] = []
  let mut title : String? = None
  let mut author : String? = None
  let mut subject : String? = None
  let mut description : String? = None
  let mut keywords : String? = None
  let mut last_modified_by : String? = None
  let mut created : String? = None
  let mut modified : String? = None
  let mut category : String? = None
  let mut content_status : String? = None
  let mut language : String? = None
  let mut application : String? = None
  let mut app_version : String? = None
  let mut company : String? = None
  let mut manager : String? = None
  let mut template : String? = None
  let sources : Array[String] = []
  let links = self.relationships() catch {
    @failure.Failure(code="source-range-required", ..) as err => raise err
    @failure.Failure(code~, message~, part~, ..) => {
      push_diagnostic(code, part, "", message, "check-package", false)
      return (empty_pptx_doc_props_metadata(), inflated_bytes, missing)
    }
  }
  fn non_empty(node : @xml.Node) -> String? {
    let text = node.text.trim().to_owned()
    if text.is_empty() {
      None
    } else {
      Some(text)
    }
  }
  let read_prop_doc = fn(
    target : String,
  ) -> @xml.Document? raise @failure.Failure {
    if self.parts.contains(target) {
      return Some(self.part_document(target))
    }
    let identity = self.opc.entry_identity(target)
    let over_inflate = match inflate_limit {
      Some(lim) => identity.decoded > lim - inflated_bytes
      None => false
    }
    let over_read = match read_limit {
      Some(lim) => identity.compressed > lim - read_bytes
      None => false
    }
    if over_inflate || over_read {
      if !missing.contains(target) {
        missing.push(target)
      }
      return None
    }
    let doc = self.part_document(target)
    inflated_bytes += identity.decoded
    read_bytes += identity.compressed
    Some(doc)
  }
  for rel in links {
    if rel.owner.is_empty() && !rel.external && rel.kind == DocPropsCoreRel {
      try {
        guard read_prop_doc(rel.target) is Some(doc) else { continue }
        sources.push(rel.target)
        for node in doc.nodes() {
          if node.parent != 0 {
            continue
          }
          if node.uri == DocPropsDcUri {
            match node.name {
              "title" => title = non_empty(node)
              "creator" => author = non_empty(node)
              "subject" => subject = non_empty(node)
              "description" => description = non_empty(node)
              "language" => language = non_empty(node)
              _ => ()
            }
          } else if node.uri == DocPropsCpUri {
            match node.name {
              "keywords" => keywords = non_empty(node)
              "lastModifiedBy" => last_modified_by = non_empty(node)
              "category" => category = non_empty(node)
              "contentStatus" => content_status = non_empty(node)
              _ => ()
            }
          } else if node.uri == DocPropsDcTermsUri {
            match node.name {
              "created" => created = non_empty(node)
              "modified" => modified = non_empty(node)
              _ => ()
            }
          }
        }
      } catch {
        @failure.Failure(code="source-range-required", ..) as err => raise err
        @failure.Failure(code~, message~, ..) =>
          push_diagnostic(
            code,
            rel.target,
            "",
            message,
            "check-metadata",
            false,
          )
      }
    }
    if rel.owner.is_empty() && !rel.external && rel.kind == DocPropsExtRel {
      try {
        guard read_prop_doc(rel.target) is Some(doc) else { continue }
        sources.push(rel.target)
        for node in doc.nodes() {
          if node.parent != 0 {
            continue
          }
          // Never read package-reported Slides/Words/Paragraphs counts.
          match node.name {
            "Application" => application = non_empty(node)
            "AppVersion" => app_version = non_empty(node)
            "Company" => company = non_empty(node)
            "Manager" => manager = non_empty(node)
            "Template" => template = non_empty(node)
            _ => ()
          }
        }
      } catch {
        @failure.Failure(code="source-range-required", ..) as err => raise err
        @failure.Failure(code~, message~, ..) =>
          push_diagnostic(
            code,
            rel.target,
            "",
            message,
            "check-metadata",
            false,
          )
      }
    }
  }
  fn opt(value : String?) -> Json {
    match value {
      Some(s) => Json(s)
      None => Json::null()
    }
  }
  let metadata : Json = {
    "title": opt(title),
    "author": opt(author),
    "subject": opt(subject),
    "description": opt(description),
    "keywords": opt(keywords),
    "lastModifiedBy": opt(last_modified_by),
    "created": opt(created),
    "modified": opt(modified),
    "category": opt(category),
    "contentStatus": opt(content_status),
    "language": opt(language),
    "application": opt(application),
    "appVersion": opt(app_version),
    "company": opt(company),
    "manager": opt(manager),
    "template": opt(template),
    "sources": sources,
  }
  (metadata, inflated_bytes, missing)
}

///|
/// Inspects the committed presentation without mutating active slide, selection, revision, or history.
pub fn Session::inspect_full(
  self : Session,
  quick_only~ : Bool = false,
  max_metadata_inflate_bytes? : Int32,
  max_read_bytes? : Int32,
) -> Json raise @failure.Failure {
  if max_metadata_inflate_bytes is Some(limit) && limit < 0 {
    @failure.reject(
      "invalid-operation", "maxMetadataInflateBytes must be non-negative",
    )
  }
  if max_read_bytes is Some(limit) && limit < 0 {
    @failure.reject("invalid-operation", "maxReadBytes must be non-negative")
  }
  let inflate_limit : Int64? = match max_metadata_inflate_bytes {
    Some(v) => Some(v.to_int64())
    None => if quick_only { Some(QuickMaxMetadataInflateBytes) } else { None }
  }
  let read_limit : Int64? = match max_read_bytes {
    Some(v) => Some(v.to_int64())
    None => if quick_only { Some(QuickMaxReadBytes) } else { None }
  }
  if self.closed {
    let closed_reason = "PPTX session is closed"
    let caps = ["view", "edit", "save", "extract", "render", "export"].map(action => {
      inspect_capability(action, "denied", closed_reason, "none", [])
    })
    return {
      "format": "pptx",
      "depth": "full",
      "status": "closed",
      "source": "measured",
      "countSource": "measured",
      "revision": self.revision,
      "contentRevision": self.content_revision,
      "metadata": empty_pptx_doc_props_metadata(),
      "metadataInflatedBytes": 0,
      "missing": Json::array([]),
      "slideCount": 0,
      "visibleSlideCount": 0,
      "slides": Json::array([]),
      "protection": {
        "readOnly": true,
        "modifyVerifier": false,
        "reason": closed_reason,
        "readOnlySlides": 0,
        "readOnlyObjects": 0,
      },
      "readOnly": true,
      "readOnlyReason": closed_reason,
      "capabilities": Json::array(caps),
      "risks": Json::array([]),
      "diagnostics": Json::array([
        inspect_diagnostic_entry(
          "closed-session", "", "", closed_reason, "reopen", false,
        ),
      ]),
      "diagnosticsTotal": 1,
      "diagnosticsTruncated": false,
    }
  }
  let mod_reason = self.modification_reason()
  let has_modify_verifier = !mod_reason.is_empty()
  let total_slides = self.slides.length()
  let mut visible_slides = 0
  let mut read_only_slides = 0
  let mut read_only_objects = 0
  let mut has_notes_error = false
  let mut has_unknown_objects = false
  let mut has_missing_drawables = false
  let mut first_local_object_readonly = ""
  let mut first_slide_readonly = ""
  let mut first_export_error = ""
  let mut first_render_issue = ""
  let mut has_images = false
  let smartart_slides : Array[String] = []
  let mut smartart_count = 0
  let media_slides : Array[String] = []
  let mut media_count = 0
  let mut media_blocked_reason = ""
  let animation_slides : Array[String] = []
  let mut animation_count = 0
  let mut animation_blocked_reason = ""
  let ole_slides : Array[String] = []
  let mut ole_count = 0
  let chart_preview_slides : Array[String] = []
  let mut chart_preview_count = 0
  let diagnostics : Array[Json] = []
  let seen_diagnostics : Set[String] = Set([])
  let mut total_diagnostics = 0
  let push_diagnostic = fn(
    code : String,
    part : String,
    object_id : String,
    message : String,
    suggested_action : String,
    approximation : Bool,
  ) {
    let key = code + "|" + part + "|" + object_id + "|" + message
    if seen_diagnostics.contains(key) {
      return
    }
    seen_diagnostics.insert(key)
    total_diagnostics += 1
    if diagnostics.length() < InspectDiagnosticLimit {
      diagnostics.push(
        inspect_diagnostic_entry(
          code, part, object_id, message, suggested_action, approximation,
        ),
      )
    }
  }
  if has_modify_verifier {
    push_diagnostic(
      "modify-verifier",
      self.main.part,
      "",
      mod_reason,
      "unlock-or-read-only",
      false,
    )
  }
  let slides_json : Array[Json] = []
  for idx, slide in self.slides {
    let part = slide.tree.part
    if !slide.hidden {
      visible_slides += 1
    }
    if !slide.read_only.is_empty() {
      read_only_slides += 1
      if first_slide_readonly.is_empty() {
        first_slide_readonly = slide.read_only
      }
    }
    let (has_notes, _, notes_part, notes_gap) = if quick_only {
      (false, "", None, None)
    } else {
      self.inspect_slide_notes(part)
    }
    if notes_gap is Some(msg) {
      has_notes_error = true
      push_diagnostic(
        "protected-notes",
        notes_part.unwrap_or(part),
        "",
        msg,
        "preserve-original",
        false,
      )
    }
    if !quick_only {
      let keys = slide.image_keys(visible_only=true)
      if !keys.is_empty() {
        has_images = true
      }
    }
    for msg in slide.diagnostics {
      let approx = slide.approximations.contains(msg)
      if !slide.hidden && !approx && first_export_error.is_empty() {
        first_export_error = msg
      }
      if !approx && first_render_issue.is_empty() {
        first_render_issue = msg
      }
      push_diagnostic(
        if approx {
          "approximation"
        } else {
          "unsupported-content"
        },
        part,
        "",
        msg,
        if approx {
          "review-visual"
        } else {
          "preserve-original"
        },
        approx,
      )
    }
    let mut slide_has_smartart = false
    let mut slide_has_media = false
    let mut slide_has_ole = false
    let mut slide_has_chart_preview = false
    for obj in slide.objects {
      let local_obj = obj.source.tree.part == part
      if local_obj && !obj.read_only.is_empty() {
        read_only_objects += 1
        if first_local_object_readonly.is_empty() {
          first_local_object_readonly = obj.read_only
        }
      }
      if obj.kind == "diagram" {
        slide_has_smartart = true
        smartart_count += 1
      }
      if obj.kind == "ole" {
        slide_has_ole = true
        ole_count += 1
      }
      if obj.media is Some(media) {
        slide_has_media = true
        media_count += 1
        if !media.reason.is_empty() && media_blocked_reason.is_empty() {
          media_blocked_reason = media.reason
        }
      }
      if obj.chart is Some(chart) &&
        (
          chart.extended is Some(_) ||
          chart.combination is Some(_) ||
          chart.uses_cartesian_preview()
        ) {
        slide_has_chart_preview = true
        chart_preview_count += 1
      }
      if obj.kind == "unsupported" {
        has_unknown_objects = true
        if first_render_issue.is_empty() {
          first_render_issue = obj.diagnostic
        }
        push_diagnostic(
          "unsupported-object",
          part,
          obj.id,
          if obj.diagnostic.is_empty() {
            "Unsupported presentation object"
          } else {
            obj.diagnostic
          },
          "preserve-original",
          false,
        )
      } else if obj.missing_drawable() {
        has_missing_drawables = true
        if first_render_issue.is_empty() {
          first_render_issue = obj.diagnostic
        }
        push_diagnostic(
          "missing-drawable",
          part,
          obj.id,
          if obj.diagnostic.is_empty() {
            "Object bounds or drawable resource cannot be resolved"
          } else {
            obj.diagnostic
          },
          "preserve-original",
          false,
        )
      }
    }
    if slide_has_smartart {
      smartart_slides.push(part)
    }
    if slide_has_media {
      media_slides.push(part)
    }
    if slide_has_ole {
      ole_slides.push(part)
    }
    if slide_has_chart_preview {
      chart_preview_slides.push(part)
    }
    let has_timing = if quick_only {
      false
    } else {
      (slide.tree.one(slide.tree.root("sld").id, "timing", uri=presentation_uri) catch {
        _ => None
      })
      is Some(_)
    }
    if has_timing {
      try {
        let items = self.read_animations(slide)
        if !items.is_empty() {
          animation_slides.push(part)
          animation_count += items.length()
        } else {
          animation_slides.push(part)
          animation_count += 1
        }
      } catch {
        @failure.Failure(code="source-range-required", ..) as err => raise err
        @failure.Failure(message~, ..) => {
          animation_slides.push(part)
          animation_count += 1
          if animation_blocked_reason.is_empty() {
            animation_blocked_reason = message
          }
          push_diagnostic(
            "protected-animation", part, "", message, "preserve-original", false,
          )
        }
      }
    }
    slides_json.push({
      "index": idx + 1,
      "part": part,
      "hidden": slide.hidden,
      "hasNotes": has_notes,
      "readOnly": !slide.read_only.is_empty(),
      "readOnlyReason": slide.read_only,
    })
  }
  let font_keys = if quick_only {
    []
  } else {
    slide_font_keys(self.slides) catch {
      _ => []
    }
  }
  let has_fonts = !font_keys.is_empty()
  let has_embedded_fonts = (self.main.one(
      self.main.root("presentation").id,
      "embeddedFontLst",
      uri=presentation_uri,
    ) catch {
      _ => None
    })
    is Some(_)
  let render_resources : Array[String] = []
  if has_fonts {
    render_resources.push("fonts")
  }
  if has_images {
    render_resources.push("images")
  }
  let edit_resources : Array[String] = if has_fonts { ["fonts"] } else { [] }
  let risks : Array[Json] = []
  if smartart_count > 0 {
    risks.push({
      "category": "preservedOriginal",
      "feature": "SmartArt",
      "count": smartart_count,
      "slides": Json::array(smartart_slides.map(p => Json(p))),
      "reason": "SmartArt cached or template drawings are read-only; source diagram XML is preserved",
    })
  }
  if media_count > 0 {
    risks.push({
      "category": if media_blocked_reason.is_empty() {
        "displayDegradation"
      } else {
        "preservedOriginal"
      },
      "feature": "media",
      "count": media_count,
      "slides": Json::array(media_slides.map(p => Json(p))),
      "reason": if media_blocked_reason.is_empty() {
        "Embedded audio/video renders as static poster frame in headless output"
      } else {
        media_blocked_reason
      },
    })
  }
  if animation_count > 0 {
    risks.push({
      "category": if animation_blocked_reason.is_empty() {
        "displayDegradation"
      } else {
        "preservedOriginal"
      },
      "feature": "animations",
      "count": animation_count,
      "slides": Json::array(animation_slides.map(p => Json(p))),
      "reason": if animation_blocked_reason.is_empty() {
        "Slide animations are omitted in static frame rendering and PDF export"
      } else {
        animation_blocked_reason
      },
    })
  }
  if has_fonts || has_embedded_fonts {
    risks.push({
      "category": "fontSubstitution",
      "feature": "fonts",
      "count": font_keys.length(),
      "fontKeys": Json::array(font_keys.map(k => Json(k))),
      "hasEmbeddedFontList": has_embedded_fonts,
      "reason": "Rendering and text reflow require host-supplied fonts matching presentation font keys",
    })
  }
  if ole_count > 0 {
    risks.push({
      "category": "preservedOriginal",
      "feature": "ole",
      "count": ole_count,
      "slides": Json::array(ole_slides.map(p => Json(p))),
      "reason": "OLE objects render from stored preview images and remain read-only",
    })
  }
  if chart_preview_count > 0 {
    risks.push({
      "category": "preservedOriginal",
      "feature": "charts",
      "count": chart_preview_count,
      "slides": Json::array(chart_preview_slides.map(p => Json(p))),
      "reason": "Extended or combination charts use read-only cached previews",
    })
  }
  if has_modify_verifier {
    risks.push({
      "category": "writeBackForbidden",
      "feature": "modifyVerifier",
      "count": 1,
      "slides": Json::array([]),
      "reason": mod_reason,
    })
  }
  let view_cap = if has_unknown_objects || has_missing_drawables {
    inspect_capability(
      "view",
      "restricted",
      if !first_render_issue.is_empty() {
        first_render_issue
      } else {
        "Some objects have unresolved geometry or unsupported content"
      },
      "partial",
      render_resources,
    )
  } else {
    inspect_capability(
      "view", "supported", "", "presentation", render_resources,
    )
  }
  let edit_cap = if has_modify_verifier {
    inspect_capability(
      "edit", "denied", mod_reason, "presentation", edit_resources,
    )
  } else if read_only_slides == total_slides && total_slides > 0 {
    inspect_capability(
      "edit", "denied", first_slide_readonly, "presentation", edit_resources,
    )
  } else if read_only_slides > 0 || read_only_objects > 0 {
    inspect_capability(
      "edit",
      "restricted",
      if !first_slide_readonly.is_empty() {
        first_slide_readonly
      } else {
        first_local_object_readonly
      },
      "partial",
      edit_resources,
    )
  } else {
    inspect_capability("edit", "supported", "", "presentation", edit_resources)
  }
  let save_cap = if self.external_media.length() > 0 {
    inspect_capability(
      "save",
      "restricted",
      "External media requires streaming save",
      "package",
      ["externalMedia"],
    )
  } else if has_modify_verifier {
    inspect_capability("save", "restricted", mod_reason, "presentation", [])
  } else {
    inspect_capability("save", "supported", "", "presentation", [])
  }
  let extract_cap = if has_unknown_objects || has_notes_error {
    inspect_capability(
      "extract",
      "restricted",
      "Some unsupported objects or protected notes report extraction gaps",
      "partial",
      [],
    )
  } else {
    inspect_capability("extract", "supported", "", "presentation", [])
  }
  let render_cap = if visible_slides == 0 {
    inspect_capability(
      "render", "restricted", "All slides are hidden; rendering requires allow_hidden=true",
      "hidden-only", render_resources,
    )
  } else if has_unknown_objects ||
    has_missing_drawables ||
    media_count > 0 ||
    animation_count > 0 {
    inspect_capability(
      "render",
      "restricted",
      if !first_render_issue.is_empty() {
        first_render_issue
      } else {
        "Headless rendering emits a static frame with media/animation degradations"
      },
      "partial",
      render_resources,
    )
  } else {
    inspect_capability(
      "render", "supported", "", "presentation", render_resources,
    )
  }
  let export_cap = if visible_slides == 0 {
    inspect_capability(
      "export", "restricted", "All slides are hidden; export requires hidden=true",
      "hidden-only", render_resources,
    )
  } else if !first_export_error.is_empty() {
    inspect_capability(
      "export", "restricted", first_export_error, "partial", render_resources,
    )
  } else {
    inspect_capability(
      "export", "supported", "", "presentation", render_resources,
    )
  }
  let protection_reason = if has_modify_verifier {
    mod_reason
  } else if !first_slide_readonly.is_empty() {
    first_slide_readonly
  } else {
    first_local_object_readonly
  }
  let (metadata, metadata_inflated_bytes, missing_parts) = self.collect_doc_props_metadata(
    push_diagnostic, inflate_limit, read_limit,
  )
  {
    "format": "pptx",
    "depth": "full",
    "status": if missing_parts.is_empty() {
      "ok"
    } else {
      "incomplete"
    },
    "source": "measured",
    "countSource": "measured",
    "revision": self.revision,
    "contentRevision": self.content_revision,
    "metadata": metadata,
    "metadataInflatedBytes": metadata_inflated_bytes.min(2147483647L).to_int(),
    "missing": missing_parts,
    "width": self.width,
    "height": self.height,
    "slideCount": total_slides,
    "visibleSlideCount": visible_slides,
    "slides": Json::array(slides_json),
    "protection": {
      "readOnly": has_modify_verifier ||
      read_only_slides > 0 ||
      read_only_objects > 0,
      "modifyVerifier": has_modify_verifier,
      "reason": protection_reason,
      "readOnlySlides": read_only_slides,
      "readOnlyObjects": read_only_objects,
    },
    "readOnly": has_modify_verifier ||
    (total_slides > 0 && read_only_slides == total_slides),
    "readOnlyReason": protection_reason,
    "capabilities": Json::array([
      view_cap, edit_cap, save_cap, extract_cap, render_cap, export_cap,
    ]),
    "risks": Json::array(risks),
    "diagnostics": Json::array(diagnostics),
    "diagnosticsTotal": total_diagnostics,
    "diagnosticsTruncated": total_diagnostics > diagnostics.length(),
  }
}
