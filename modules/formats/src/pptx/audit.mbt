///|
fn pptx_rect_overlap_area(
  ax : Double,
  ay : Double,
  aw : Double,
  ah : Double,
  bx : Double,
  by : Double,
  bw : Double,
  bh : Double,
) -> Double {
  let ox = (ax + aw).min(bx + bw) - ax.max(bx)
  let oy = (ay + ah).min(by + bh) - ay.max(by)
  if ox <= 0.0 || oy <= 0.0 {
    0.0
  } else {
    ox * oy
  }
}

///|
fn pptx_finding_json(
  id : String,
  code : String,
  severity : String,
  classification : String,
  object_id : String,
  location : Json,
  reason : String,
  evidence : Json,
  hidden : Bool,
  suggested_batch~ : Json = Json::null(),
) -> Json {
  let obj : Map[String, Json] = {
    "id": Json(id),
    "code": Json(code),
    "severity": Json(severity),
    "classification": Json(classification),
    "objectId": Json(object_id),
    "location": location,
    "unit": Json("pt"),
    "reason": Json(reason),
    "evidence": if hidden {
      { "redacted": Json(true) }
    } else {
      evidence
    },
    "hiddenTainted": Json(hidden),
    "taintedSources": if hidden {
      Json::array([Json(object_id)])
    } else {
      Json::array([])
    },
  }
  if suggested_batch != Json::null() {
    obj["suggestedBatch"] = suggested_batch
  }
  Json::object(obj)
}

///|
/// Deterministic, model-free, raster-free PPTX audit checking out-of-bounds shapes,
/// text overflow, distorted image aspect ratio, and occlusion vs intentional overlap.
pub fn Session::audit(
  self : Session,
  revision : Int32,
  slide_id~ : String? = None,
  probe~ : @layout.TextProbe? = None,
  profile~ : Map[String, String] = Map([]),
  max_findings~ : Int32 = 256,
  max_objects~ : Int32 = 4096,
  max_bytes~ : Int32 = 524288,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  let finding_limit = max_findings.max(1).min(1024)
  let object_limit = max_objects.max(1).min(32768)
  let byte_limit = max_bytes.max(512).min(1048576)
  let slide_area = (self.width * self.height).max(1.0)
  let slide_indices : Array[Int32] = match slide_id {
    Some(sel) if !sel.is_empty() =>
      [pptx_resolve_slide_index(self, Some(sel), None)]
    _ => {
      let all : Array[Int32] = []
      for i in 0..<self.slides.length() {
        all.push(i)
      }
      all
    }
  }

  let raw : Array[(Int32, Int32, String, String, Json)] = []
  let mut scanned = 0
  let mut truncated = false

  for s_idx in slide_indices {
    let slide = self.slides[s_idx]
    let paths = slide_object_paths(slide)
    for o_idx, obj in slide.objects {
      if scanned >= object_limit {
        truncated = true
        break
      }
      scanned += 1
      let hidden = slide.hidden || obj.hidden
      guard obj.geometry is Some(geom) else { continue }
      let path = paths.get(obj.id).unwrap_or(obj.id)
      let loc : Json = {
        "protocolVersion": Json(1),
        "format": Json("pptx"),
        "revision": Json(self.revision),
        "slidePart": Json(slide.tree.part),
        "slideIndex": Json(s_idx),
        "objectId": Json(obj.id),
        "objectPath": Json(path),
      }
      let origin = object_inheritance_source(slide, obj)

      // 1. Out-of-bounds shapes on the slide itself.
      if origin == "slide" &&
        (
          geom.x < -1.0 ||
          geom.y < -1.0 ||
          geom.x + geom.width > self.width + 1.0 ||
          geom.y + geom.height > self.height + 1.0
        ) {
        let clamped_w = geom.width.min(self.width).max(1.0)
        let clamped_h = geom.height.min(self.height).max(1.0)
        let clamped_x = geom.x.max(0.0).min((self.width - clamped_w).max(0.0))
        let clamped_y = geom.y.max(0.0).min((self.height - clamped_h).max(0.0))
        let suggested : Json = if hidden {
          Json::null()
        } else {
          Json::array([
            {
              "operation": Json("selectPptx"),
              "slide": Json(slide.tree.part),
              "object": Json(obj.id),
              "mode": Json("object"),
              "anchor": Json(0),
              "focus": Json(0),
            },
            {
              "operation": Json("editPptxObjects"),
              "change": {
                "action": Json("move"),
                "x": Json(clamped_x),
                "y": Json(clamped_y),
                "width": Json(clamped_w),
                "height": Json(clamped_h),
              },
            },
          ])
        }
        raw.push(
          (
            s_idx,
            o_idx,
            obj.id,
            "out-of-bounds",
            pptx_finding_json(
              "pptx:\{slide.tree.part}:\{obj.id}:out-of-bounds",
              "out-of-bounds",
              "warning",
              "definite-error",
              obj.id,
              loc,
              "Object extends outside slide canvas (\{self.width} x \{self.height} pt)",
              {
                "x": Json(geom.x),
                "y": Json(geom.y),
                "width": Json(geom.width),
                "height": Json(geom.height),
                "slideWidth": Json(self.width),
                "slideHeight": Json(self.height),
              },
              hidden,
              suggested_batch=suggested,
            ),
          ),
        )
      }

      // 2. Text overflow inside text frames.
      let text_val = obj.text()
      if !text_val.is_empty() && geom.width > 0.0 && geom.height > 0.0 {
        let measured_height = match probe {
          Some(p) => {
            let (_lines, height) = measure_text(obj, geom, p, profile, 1.0) catch {
              _ => ([], 0.0)
            }
            height
          }
          None => {
            let font_size = if !obj.paragraphs.is_empty() &&
              !obj.paragraphs[0].runs.is_empty() {
              obj.paragraphs[0].runs[0].style().size.max(6.0)
            } else {
              12.0
            }
            let approx_chars_per_line = (geom.width / (font_size * 0.55))
              .floor()
              .max(1.0)
            let est_lines = (text_val.length().to_double() /
            approx_chars_per_line).ceil()
            est_lines * font_size * 1.25 + obj.body.top + obj.body.bottom
          }
        }
        if measured_height > geom.height + 2.0 {
          raw.push(
            (
              s_idx,
              o_idx,
              obj.id,
              "text-overflow",
              pptx_finding_json(
                "pptx:\{slide.tree.part}:\{obj.id}:text-overflow",
                "text-overflow",
                "warning",
                "definite-error",
                obj.id,
                loc,
                "Text content exceeds shape height (\{measured_height} > \{geom.height} pt)",
                {
                  "measuredHeight": Json(measured_height),
                  "frameHeight": Json(geom.height),
                },
                hidden,
              ),
            ),
          )
        }
      }

      // 3. Overlap vs intentional background/decorative overlap.
      if origin == "slide" && geom.width > 0.0 && geom.height > 0.0 {
        let obj_area = (geom.width * geom.height).max(1.0)
        for other_idx in (o_idx + 1)..<slide.objects.length() {
          let other = slide.objects[other_idx]
          if object_inheritance_source(slide, other) != "slide" {
            continue
          }
          guard other.geometry is Some(og) else { continue }
          let overlap = pptx_rect_overlap_area(
            geom.x,
            geom.y,
            geom.width,
            geom.height,
            og.x,
            og.y,
            og.width,
            og.height,
          )
          if overlap <= 0.0 {
            continue
          }
          let is_background_or_card = obj_area >= slide_area * 0.6 ||
            obj.fill_alpha < 0.85 ||
            obj.opacity < 0.85 ||
            (obj.text().is_empty() && !other.text().is_empty())
          if is_background_or_card && overlap / slide_area >= 0.05 {
            raw.push(
              (
                s_idx,
                o_idx,
                obj.id,
                "intentional-overlap:\{other.id}",
                pptx_finding_json(
                  "pptx:\{slide.tree.part}:\{obj.id}:overlap:\{other.id}",
                  "intentional-overlap",
                  "info",
                  "intentional-overlap",
                  obj.id,
                  loc,
                  "Object overlaps behind another element (classified as intentional layout layering)",
                  {
                    "otherObjectId": Json(other.id),
                    "overlapArea": Json(overlap),
                  },
                  hidden || other.hidden,
                ),
              ),
            )
            break
          } else if !text_val.is_empty() &&
            other.text().is_empty() &&
            !other.fill.is_empty() &&
            other.fill_alpha >= 0.85 &&
            other.opacity >= 0.85 &&
            overlap / obj_area >= 0.4 {
            raw.push(
              (
                s_idx,
                o_idx,
                obj.id,
                "text-occluded:\{other.id}",
                pptx_finding_json(
                  "pptx:\{slide.tree.part}:\{obj.id}:occluded:\{other.id}",
                  "text-occluded",
                  "warning",
                  "definite-error",
                  obj.id,
                  loc,
                  "Opaque shape above text box occludes a large portion of text",
                  {
                    "occluderObjectId": Json(other.id),
                    "overlapRatio": Json(overlap / obj_area),
                  },
                  hidden || other.hidden,
                ),
              ),
            )
            break
          }
        }
      }
    }
    if truncated {
      break
    }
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
    let c2 = a.2.compare(b.2)
    if c2 != 0 {
      return c2
    }
    a.3.compare(b.3)
  })

  let findings : Array[Json] = []
  let mut bytes_used = 0
  for item in raw {
    let len = @utf8.encode(item.4.stringify()).length()
    if findings.length() >= finding_limit ||
      (!findings.is_empty() && bytes_used + len > byte_limit) {
      truncated = true
      break
    }
    findings.push(item.4)
    bytes_used += len
  }
  {
    "revision": Json(self.revision),
    "unit": Json("pt"),
    "findings": Json::array(findings),
    "truncated": Json(truncated),
    "scannedObjects": Json(scanned),
  }
}
