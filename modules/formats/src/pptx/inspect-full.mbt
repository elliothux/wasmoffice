///|
const InspectDiagnosticLimit : Int32 = 128

///|
fn Session::inspect_slide_notes(
  self : Session,
  slide_part : String,
) -> (Bool, String, String?, String?) {
  try {
    match self.read_notes(slide_part) {
      Some(notes) =>
        (!notes.text.is_empty(), notes.text, Some(notes.tree.part), None)
      None => (false, "", None, None)
    }
  } catch {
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
/// Inspects the committed presentation without mutating active slide, selection, revision, or history.
pub fn Session::inspect_full(self : Session) -> Json {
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
    let (has_notes, _, notes_part, notes_gap) = self.inspect_slide_notes(part)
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
    let keys = slide.image_keys(visible_only=true)
    if !keys.is_empty() {
      has_images = true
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
    let has_timing = (slide.tree.one(
        slide.tree.root("sld").id,
        "timing",
        uri=presentation_uri,
      ) catch {
        _ => None
      })
      is Some(_)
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
  let font_keys = slide_font_keys(self.slides) catch { _ => [] }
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
  {
    "format": "pptx",
    "depth": "full",
    "status": "ok",
    "source": "measured",
    "countSource": "measured",
    "revision": self.revision,
    "contentRevision": self.content_revision,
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
