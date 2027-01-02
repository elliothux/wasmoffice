///|
/// Shared JSON parsers, font licensing helpers, scene extraction, and binary output
/// builders for isolated on-demand `output-*` WasmGC foreign libraries.
/// Zero format, OOXML, PDF, or view module imports.

///|
pub fn default_text_style(family : String) -> @text.TextStyle {
  {
    font_family: family,
    font_size_pt: 12.0,
    weight: 400,
    italic: false,
    line_height_mult: 1.2,
    letter_spacing_pt: 0.0,
    tab_stop_pt: 36.0,
    base_direction: @text.Ltr,
  }
}

///|
/// Parsed font environment together with SFNT reverse `cmap` maps, OS/2-derived
/// licenses, and raw SFNT buffers for licensed TrueType embedding.
pub(all) struct ParsedOutputFontEnv {
  font_env : @fonts.LayoutFontEnv
  glyph_unicode : Map[UInt64, Map[UInt32, String]]?
  derived_licenses : ReadOnlyArray[@print.OutputFontLicense]
  sfnt_entries : ReadOnlyArray[(UInt64, Bytes, Int32)]
}

///|
/// Deterministic non-zero 64-bit FNV-1a identifier for OPC media parts.
pub fn media_asset_id(part_name : String) -> UInt64 {
  let mut hash = 0xCBF2_9CE4_8422_2325UL
  for ch in part_name.to_lower() {
    hash = (hash ^ ch.to_int().to_uint64()) * 0x0000_0100_0000_01B3UL
  }
  let masked = hash & 0x7FFF_FFFF_FFFF_FFFFUL
  if masked == 0UL {
    1UL
  } else {
    masked
  }
}

///|
/// Parses optional `imageAssets` entries supplied over the wire (`rgbaSlot` or `pngSlot`).
pub fn parse_image_assets(
  obj : Map[String, Json],
  inputs : @wire_common.InputList,
) -> Result[
  (ReadOnlyArray[@print.OutputImageAsset], Map[String, @print.OutputImageAsset]),
  String,
] {
  let list : Array[@print.OutputImageAsset] = []
  let by_part : Map[String, @print.OutputImageAsset] = Map([])
  match obj.get("imageAssets") {
    None | Some(Null) => return Ok(([], by_part))
    Some(Array(items)) =>
      for item in items {
        guard item is Object(entry) else {
          return Err("imageAssets entry must be an object")
        }
        let part_name = match @wire_common.opt_string(entry, "partName") {
          Ok(v) => v
          Err(msg) => return Err(msg)
        }
        let img_id = match @wire_common.opt_uint64(entry, "imgId") {
          Ok(Some(v)) => v
          Ok(None) =>
            match part_name {
              Some(p) if !p.is_empty() => media_asset_id(p)
              _ => return Err("imageAssets entry requires imgId or partName")
            }
          Err(msg) => return Err(msg)
        }
        let img_ver = match @wire_common.opt_uint64(entry, "imgVer") {
          Ok(Some(v)) => v
          Ok(None) => 1UL
          Err(msg) => return Err(msg)
        }
        let asset = match @wire_common.opt_int32(entry, "rgbaSlot") {
          Err(msg) => return Err(msg)
          Ok(Some(slot)) => {
            guard inputs.get(slot) is Some(rgba_pixels) else {
              return Err("missing RGBA image input at slot \{slot}")
            }
            let width = match @wire_common.require_int32(entry, "width") {
              Ok(v) => v
              Err(msg) => return Err(msg)
            }
            let height = match @wire_common.require_int32(entry, "height") {
              Ok(v) => v
              Err(msg) => return Err(msg)
            }
            let a : @print.OutputImageAsset = {
              img_id,
              img_ver,
              width,
              height,
              rgba_pixels,
            }
            a.validate() catch {
              err => return Err(@wire_common.core_error_message(err))
            }
            a
          }
          Ok(None) =>
            match @wire_common.opt_int32(entry, "pngSlot") {
              Err(msg) => return Err(msg)
              Ok(Some(slot)) => {
                guard inputs.get(slot) is Some(png_bytes) else {
                  return Err("missing PNG image input at slot \{slot}")
                }
                decode_png_rgba(
                  png_bytes,
                  img_id,
                  img_ver,
                  part_name=part_name.unwrap_or("png"),
                ) catch {
                  err => return Err(@wire_common.core_error_message(err))
                }
              }
              Ok(None) =>
                return Err("imageAssets entry requires rgbaSlot or pngSlot")
            }
        }
        list.push(asset)
        match part_name {
          Some(p) if !p.is_empty() => {
            by_part[p] = asset
            by_part[p.to_lower()] = asset
          }
          _ => ()
        }
      }
    Some(_) => return Err("field 'imageAssets' must be an array")
  }
  Ok((ReadOnlyArray::from_array(list), by_part))
}

///|
/// Merges image asset lists by `(img_id, img_ver)`, letting `overrides` replace matching keys.
pub fn merge_image_assets(
  base : ReadOnlyArray[@print.OutputImageAsset],
  overrides : ReadOnlyArray[@print.OutputImageAsset],
) -> ReadOnlyArray[@print.OutputImageAsset] {
  if overrides.is_empty() {
    return base
  }
  if base.is_empty() {
    return overrides
  }
  let by_key : Map[(UInt64, UInt64), @print.OutputImageAsset] = Map([])
  let order : Array[(UInt64, UInt64)] = []
  for a in base {
    let k = (a.img_id, a.img_ver)
    if !by_key.contains(k) {
      order.push(k)
    }
    by_key[k] = a
  }
  for a in overrides {
    let k = (a.img_id, a.img_ver)
    if !by_key.contains(k) {
      order.push(k)
    }
    by_key[k] = a
  }
  let out : Array[@print.OutputImageAsset] = Array(capacity=order.length())
  for k in order {
    if by_key.get(k) is Some(a) {
      out.push(a)
    }
  }
  ReadOnlyArray::from_array(out)
}

///|
pub fn parse_output_font_env(
  obj : Map[String, Json],
  inputs : @wire_common.InputList,
) -> Result[ParsedOutputFontEnv, String] {
  let explicit_primary = match
    @wire_common.opt_string(obj, "primaryFontFamily") {
    Ok(Some(s)) if !s.is_empty() => Some(s)
    Ok(_) => None
    Err(msg) => return Err(msg)
  }
  let faces : Array[@fonts.FontFaceMetrics] = []
  let glyph_unicode : Map[UInt64, Map[UInt32, String]] = Map([])
  let derived_licenses : Array[@print.OutputFontLicense] = []
  let sfnt_entries : Array[(UInt64, Bytes, Int32)] = []
  match obj.get("fonts") {
    None | Some(Null) => {
      let default_family = explicit_primary.unwrap_or("Noto Sans")
      faces.push(
        @fonts.FontFaceMetrics::new(
          face_id=1UL,
          version=1UL,
          family=default_family,
          weight=400,
          italic=false,
          units_per_em=1000,
          ascent=800,
          descent=200,
          line_gap=0,
          languages=["en"],
          default_advance_units=Some(500),
          covers_unmapped=true,
          glyph_id_salt=0U,
        ),
      )
    }
    Some(Array(items)) =>
      for item in items {
        guard item is Object(f) else {
          return Err("fonts entry must be an object")
        }
        let face_id = match @wire_common.require_uint64(f, "faceId") {
          Ok(v) => v
          Err(msg) => return Err(msg)
        }
        let version = match @wire_common.opt_uint64(f, "version") {
          Ok(Some(v)) => v
          Ok(None) => 1UL
          Err(msg) => return Err(msg)
        }
        let family = match @wire_common.require_string(f, "family") {
          Ok(v) => v
          Err(msg) => return Err(msg)
        }
        let weight = match @wire_common.opt_int32(f, "weight") {
          Ok(Some(v)) => v
          Ok(None) => 400
          Err(msg) => return Err(msg)
        }
        let italic = match @wire_common.opt_bool(f, "italic") {
          Ok(Some(v)) => v
          Ok(None) => false
          Err(msg) => return Err(msg)
        }
        let face_index = match @wire_common.opt_int32(f, "faceIndex") {
          Ok(Some(v)) => v
          Ok(None) => 0
          Err(msg) => return Err(msg)
        }
        match @wire_common.opt_int32(f, "sfntSlot") {
          Err(msg) => return Err(msg)
          Ok(Some(slot)) => {
            guard inputs.get(slot) is Some(bytes) else {
              return Err("missing SFNT font input at slot \{slot}")
            }
            let meta = @fonts.inspect_ttc_face(bytes[:], face_index) catch {
              err => return Err(@wire_common.core_error_message(err))
            }
            let metrics = @fonts.FontFaceMetrics::from_sfnt(
              bytes[:],
              face_index~,
              face_id~,
              version~,
              family_override=family,
            ) catch {
              err => return Err(@wire_common.core_error_message(err))
            }
            let rev_cmap = extract_sfnt_gid_to_unicode(bytes[:], meta) catch {
              err => return Err(@wire_common.core_error_message(err))
            }
            if !rev_cmap.is_empty() {
              glyph_unicode[face_id] = rev_cmap
            }
            derived_licenses.push(
              @print.OutputFontLicense::from_os2(
                face_id~,
                family=metrics.family,
                os2_version=meta.os2_version,
                fs_type_raw=meta.fs_type_raw,
                is_collection=meta.kind == @fonts.Collection,
              ),
            )
            sfnt_entries.push((face_id, bytes, face_index))
            faces.push(metrics)
          }
          Ok(None) =>
            faces.push(
              @fonts.FontFaceMetrics::new(
                face_id~,
                version~,
                family~,
                weight~,
                italic~,
                units_per_em=1000,
                ascent=800,
                descent=200,
                line_gap=0,
                languages=["en"],
                default_advance_units=Some(500),
                covers_unmapped=true,
                glyph_id_salt=0U,
              ),
            )
        }
      }
    Some(_) => return Err("field 'fonts' must be an array")
  }
  let primary = match explicit_primary {
    Some(p) => p
    None => if faces.is_empty() { "Noto Sans" } else { faces[0].family }
  }
  let fallback_families : Array[String] = []
  let seen_fams : Map[String, Bool] = Map([])
  let norm_primary = @fonts.normalize_family_name(primary)
  if !norm_primary.is_empty() {
    seen_fams[norm_primary] = true
  }
  for face in faces {
    let norm = @fonts.normalize_family_name(face.family)
    if !norm.is_empty() && !seen_fams.contains(norm) {
      seen_fams[norm] = true
      fallback_families.push(face.family)
    }
  }
  let unicode_opt = if glyph_unicode.is_empty() {
    None
  } else {
    Some(glyph_unicode)
  }
  Ok({
    font_env: @fonts.LayoutFontEnv::new(
      primary_family=primary,
      fallback_families=ReadOnlyArray::from_array(fallback_families),
      faces=ReadOnlyArray::from_array(faces),
    ),
    glyph_unicode: unicode_opt,
    derived_licenses: ReadOnlyArray::from_array(derived_licenses),
    sfnt_entries: ReadOnlyArray::from_array(sfnt_entries),
  })
}

///|
pub fn parse_font_licenses(
  obj : Map[String, Json],
  key : String,
) -> Result[ReadOnlyArray[@print.OutputFontLicense], String] {
  match obj.get(key) {
    None | Some(Null) => Ok([])
    Some(Array(items)) => {
      let out : Array[@print.OutputFontLicense] = []
      for item in items {
        guard item is Object(entry) else {
          return Err("font license entry must be an object")
        }
        let face_id = match @wire_common.require_uint64(entry, "faceId") {
          Ok(v) => v
          Err(msg) => return Err(msg)
        }
        let family = match @wire_common.require_string(entry, "family") {
          Ok(v) => v
          Err(msg) => return Err(msg)
        }
        let os2_version = match @wire_common.opt_int32(entry, "os2Version") {
          Ok(v) => v
          Err(msg) => return Err(msg)
        }
        let fs_type_raw = match @wire_common.opt_int32(entry, "fsTypeRaw") {
          Ok(v) => v
          Err(msg) => return Err(msg)
        }
        let is_collection = match @wire_common.opt_bool(entry, "isCollection") {
          Ok(Some(v)) => v
          Ok(None) => false
          Err(msg) => return Err(msg)
        }
        if os2_version is Some(_) || fs_type_raw is Some(_) {
          out.push(
            @print.OutputFontLicense::from_os2(
              face_id~,
              family~,
              os2_version~,
              fs_type_raw~,
              is_collection~,
            ),
          )
        } else {
          let print_allowed = match
            @wire_common.opt_bool(entry, "printAllowed") {
            Ok(Some(v)) => v
            Ok(None) => true
            Err(msg) => return Err(msg)
          }
          let embed_allowed = match
            @wire_common.opt_bool(entry, "embedAllowed") {
            Ok(Some(v)) => v
            Ok(None) => true
            Err(msg) => return Err(msg)
          }
          out.push(
            @print.OutputFontLicense::from_permissions(
              face_id~,
              family~,
              permissions=@fonts.FontPermissions::all_allowed(),
              print_allowed~,
              embed_allowed~,
            ),
          )
        }
      }
      Ok(ReadOnlyArray::from_array(out))
    }
    Some(_) => Err("field '\{key}' must be an array")
  }
}

///|
fn parse_rect(
  obj : Map[String, Json],
  key : String,
) -> Result[@scene.Rect?, String] {
  match obj.get(key) {
    None | Some(Null) => Ok(None)
    Some(Object(r)) => {
      let x = match @wire_common.require_double(r, "x") {
        Ok(v) => v
        Err(msg) => return Err(msg)
      }
      let y = match @wire_common.require_double(r, "y") {
        Ok(v) => v
        Err(msg) => return Err(msg)
      }
      let w = match @wire_common.require_double(r, "w") {
        Ok(v) => v
        Err(msg) => return Err(msg)
      }
      let h = match @wire_common.require_double(r, "h") {
        Ok(v) => v
        Err(msg) => return Err(msg)
      }
      Ok(Some({ x, y, w, h, }))
    }
    Some(_) => Err("field '\{key}' must be a rect object")
  }
}

///|
pub fn parse_print_config(
  obj : Map[String, Json],
  default_licenses : ReadOnlyArray[@print.OutputFontLicense],
) -> Result[@print.PrintJobConfig, String] {
  let defaults = @print.PrintJobConfig::default()
  let cfg_obj = match obj.get("config") {
    None | Some(Null) => obj
    Some(Object(c)) => c
    Some(_) => return Err("field 'config' must be an object")
  }
  let page_range : @print.PrintPageRange = match cfg_obj.get("pageRange") {
    None | Some(Null) | Some(String("all")) => All
    Some(Object(r)) => {
      let kind = match @wire_common.require_string(r, "kind") {
        Ok(s) => s
        Err(msg) => return Err(msg)
      }
      if kind == "range" {
        let start_page = match @wire_common.require_int32(r, "startPage") {
          Ok(v) => v
          Err(msg) => return Err(msg)
        }
        let end_page = match @wire_common.require_int32(r, "endPage") {
          Ok(v) => v
          Err(msg) => return Err(msg)
        }
        Range(start_page~, end_page~)
      } else if kind == "explicit" {
        guard r.get("pages") is Some(Array(items)) else {
          return Err("explicit pageRange requires array field 'pages'")
        }
        let pages : Array[Int32] = []
        for item in items {
          guard item is Number(n, ..) else {
            return Err("explicit pageRange pages must be integers")
          }
          let v = n.to_int()
          if v.to_double() != n {
            return Err("explicit pageRange pages must be 32-bit integers")
          }
          pages.push(v)
        }
        Explicit(ReadOnlyArray::from_array(pages))
      } else {
        return Err("unknown pageRange kind: '\{kind}'")
      }
    }
    Some(_) => return Err("invalid field 'pageRange'")
  }
  let paper_size : @print.PrintPaperSize = match cfg_obj.get("paperSize") {
    None | Some(Null) | Some(String("letter")) => Letter
    Some(String("a4")) => A4
    Some(Object(p)) => {
      let width_pt = match @wire_common.require_double(p, "widthPt") {
        Ok(v) => v
        Err(msg) => return Err(msg)
      }
      let height_pt = match @wire_common.require_double(p, "heightPt") {
        Ok(v) => v
        Err(msg) => return Err(msg)
      }
      Custom(width_pt~, height_pt~)
    }
    Some(_) => return Err("invalid field 'paperSize'")
  }
  let orientation : @print.PrintOrientation = match
    @wire_common.opt_string(cfg_obj, "orientation") {
    Ok(None) | Ok(Some("portrait")) => Portrait
    Ok(Some("landscape")) => Landscape
    Ok(Some(other)) => return Err("invalid orientation: '\{other}'")
    Err(msg) => return Err(msg)
  }
  let scale : @print.PrintScaleMode = match cfg_obj.get("scale") {
    None | Some(Null) | Some(String("fitToPage")) => FitToPage
    Some(String("actualSize")) => ActualSize
    Some(Object(s)) => {
      let pct = match @wire_common.require_double(s, "percent") {
        Ok(v) => v
        Err(msg) => return Err(msg)
      }
      Percent(pct)
    }
    Some(_) => return Err("invalid field 'scale'")
  }
  let margin_pt = match @wire_common.opt_double(cfg_obj, "marginPt") {
    Ok(Some(v)) => v
    Ok(None) => defaults.margin_pt
    Err(msg) => return Err(msg)
  }
  let worksheet_print_area = match parse_rect(cfg_obj, "worksheetPrintArea") {
    Ok(r) => r
    Err(msg) => return Err(msg)
  }
  let slide_dimensions : (Double, Double)? = match
    cfg_obj.get("slideDimensions") {
    None | Some(Null) => None
    Some(Object(d)) => {
      let w = match @wire_common.require_double(d, "widthPt") {
        Ok(v) => v
        Err(msg) => return Err(msg)
      }
      let h = match @wire_common.require_double(d, "heightPt") {
        Ok(v) => v
        Err(msg) => return Err(msg)
      }
      Some((w, h))
    }
    Some(_) => return Err("field 'slideDimensions' must be an object")
  }
  let pdf_rotation = match @wire_common.opt_int32(cfg_obj, "pdfRotation") {
    Ok(v) => v
    Err(msg) => return Err(msg)
  }
  let font_licenses = match cfg_obj.get("fontLicenses") {
    None | Some(Null) => default_licenses
    Some(_) =>
      match parse_font_licenses(cfg_obj, "fontLicenses") {
        Ok(l) => @print.merge_font_licenses(default_licenses, l)
        Err(msg) => return Err(msg)
      }
  }
  Ok({
    page_range,
    paper_size,
    orientation,
    scale,
    margin_pt,
    worksheet_print_area,
    slide_dimensions,
    pdf_rotation,
    font_licenses,
  })
}

///|
pub fn parse_vector_pdf_options(
  obj : Map[String, Json],
  default_licenses : ReadOnlyArray[@print.OutputFontLicense],
) -> Result[@vectorpdf.VectorPdfOptions, String] {
  let defaults = @vectorpdf.VectorPdfOptions::default()
  let opt_obj = match obj.get("options") {
    None | Some(Null) => obj
    Some(Object(o)) => o
    Some(_) => return Err("field 'options' must be an object")
  }
  let title = match @wire_common.opt_string(opt_obj, "title") {
    Ok(v) => v
    Err(msg) => return Err(msg)
  }
  let producer = match @wire_common.opt_string(opt_obj, "producer") {
    Ok(Some(v)) => v
    Ok(None) => defaults.producer
    Err(msg) => return Err(msg)
  }
  let compress_streams = match
    @wire_common.opt_bool(opt_obj, "compressStreams") {
    Ok(Some(v)) => v
    Ok(None) => defaults.compress_streams
    Err(msg) => return Err(msg)
  }
  let require_explicit_font_license = match
    @wire_common.opt_bool(opt_obj, "requireExplicitFontLicense") {
    Ok(Some(v)) => v
    Ok(None) => defaults.require_explicit_font_license
    Err(msg) => return Err(msg)
  }
  let embed_font_requested = match
    @wire_common.opt_bool(opt_obj, "embedFontRequested") {
    Ok(Some(v)) => v
    Ok(None) => defaults.embed_font_requested
    Err(msg) => return Err(msg)
  }
  let lossy_fallback = match @wire_common.opt_bool(opt_obj, "lossyFallback") {
    Ok(Some(v)) => v
    Ok(None) => defaults.lossy_fallback
    Err(msg) => return Err(msg)
  }
  let font_licenses = match opt_obj.get("fontLicenses") {
    None | Some(Null) => default_licenses
    Some(_) =>
      match parse_font_licenses(opt_obj, "fontLicenses") {
        Ok(l) => @print.merge_font_licenses(default_licenses, l)
        Err(msg) => return Err(msg)
      }
  }
  Ok({
    title,
    producer,
    compress_streams,
    font_licenses,
    require_explicit_font_license,
    embed_font_requested,
    lossy_fallback,
  })
}

///|
pub fn extract_scene_nodes_and_tables(
  frame : @scene.SceneFrame,
) -> Result[
  (ReadOnlyArray[@scene.DrawNode], ReadOnlyArray[@scene.SceneDeltaOp]),
  String,
] {
  let player = @scene.ScenePlayer::new()
  for res in frame.required_resources() {
    player.register_resource(res)
  }
  match player.apply_scene_frame(frame) {
    Applied(..) => {
      let spatials : Map[UInt32, @scene.Mat2D] = Map([])
      let spatial_order : Array[UInt32] = []
      let clips : Map[UInt32, @scene.ClipSpec] = Map([])
      let clip_order : Array[UInt32] = []
      let styles : Map[UInt32, @scene.StyleSpec] = Map([])
      let style_order : Array[UInt32] = []
      for op in frame.ops() {
        match op {
          UpsertSpatial(spatial_id~, matrix~) => {
            if !spatials.contains(spatial_id) {
              spatial_order.push(spatial_id)
            }
            spatials[spatial_id] = matrix
          }
          RemoveSpatial(spatial_id~) => spatials.remove(spatial_id)
          UpsertClip(clip_id~, clip~) => {
            if !clips.contains(clip_id) {
              clip_order.push(clip_id)
            }
            clips[clip_id] = clip
          }
          RemoveClip(clip_id~) => clips.remove(clip_id)
          UpsertStyle(style_id~, style~) => {
            if !styles.contains(style_id) {
              style_order.push(style_id)
            }
            styles[style_id] = style
          }
          RemoveStyle(style_id~) => styles.remove(style_id)
          _ => ()
        }
      }
      let table_ops : Array[@scene.SceneDeltaOp] = []
      for id in spatial_order {
        if spatials.get(id) is Some(matrix) {
          table_ops.push(@scene.UpsertSpatial(spatial_id=id, matrix~))
        }
      }
      for id in clip_order {
        if clips.get(id) is Some(clip) {
          table_ops.push(@scene.UpsertClip(clip_id=id, clip~))
        }
      }
      for id in style_order {
        if styles.get(id) is Some(style) {
          table_ops.push(@scene.UpsertStyle(style_id=id, style~))
        }
      }
      Ok((player.snapshot_nodes_sorted(), ReadOnlyArray::from_array(table_ops)))
    }
    WaitingForResource(..) => Err("missing scene resource during export")
    NeedResync(..) => Err("unexpected scene resync during export")
    Rejected(reason~) => Err(reason)
  }
}

///|
pub fn extract_scene_nodes(
  frame : @scene.SceneFrame,
) -> Result[ReadOnlyArray[@scene.DrawNode], String] {
  match extract_scene_nodes_and_tables(frame) {
    Ok((nodes, _)) => Ok(nodes)
    Err(msg) => Err(msg)
  }
}

///|
fn rect_json(rect : @scene.Rect) -> Json {
  Json::object({
    "x": Json::number(rect.x),
    "y": Json::number(rect.y),
    "w": Json::number(rect.w),
    "h": Json::number(rect.h),
  })
}

///|
pub fn build_print_job_response(
  outputs : @wire_common.OutputStore,
  job : @print.PrintJobOutput,
  page_tables? : Map[Int32, ReadOnlyArray[@scene.SceneDeltaOp]],
) -> String {
  let pages_json : Array[Json] = []
  for p in job.pages {
    let scene_ops : Array[@scene.SceneDeltaOp] = []
    match page_tables {
      Some(map) =>
        match map.get(p.layout.source_page_index) {
          Some(tables) =>
            for op in tables {
              scene_ops.push(op)
            }
          None => ()
        }
      None => ()
    }
    for node in p.scene_nodes {
      scene_ops.push(@scene.InsertNode(node))
    }
    let frame = @scene.SceneFrame::Reset(
      generation=1UL,
      doc_version=1UL,
      required_resources=[],
      ops=ReadOnlyArray::from_array(scene_ops),
    )
    let wosc = match @scene.encode_scene_frame(frame) {
      Ok(b) => b
      Err(msg) => return @wire_common.err_json(UnsupportedConstruct, msg)
    }
    let output_slot = outputs.push(wosc)
    let l = p.layout
    pages_json.push(
      Json::object({
        "sourcePageIndex": @wire_common.i32_json(l.source_page_index),
        "outputPageNumber": @wire_common.i32_json(l.output_page_number),
        "paperWidthPt": Json::number(l.paper_width_pt),
        "paperHeightPt": Json::number(l.paper_height_pt),
        "contentRect": rect_json(l.content_rect),
        "sourceRect": rect_json(l.source_rect),
        "pdfRotationDeg": @wire_common.i32_json(l.pdf_rotation_deg),
        "scaleFactor": Json::number(l.scale_factor),
        "offsetXPt": Json::number(l.offset_x_pt),
        "offsetYPt": Json::number(l.offset_y_pt),
        "drawOpCount": @wire_common.i32_json(p.scene_nodes.length()),
        "outputSlot": @wire_common.i32_json(output_slot),
        "byteLength": @wire_common.i32_json(wosc.length()),
      }),
    )
  }
  @wire_common.ok_json(
    Json::object({
      "totalSourcePages": @wire_common.i32_json(job.total_source_pages),
      "selectedPages": @wire_common.i32_json(job.selected_pages),
      "totalDrawOps": @wire_common.i32_json(job.total_draw_ops),
      "pages": Json::array(pages_json),
    }),
  )
}

///|
pub fn build_vector_pdf_response(
  outputs : @wire_common.OutputStore,
  res : @vectorpdf.VectorPdfResult,
) -> String {
  let output_slot = outputs.push(res.pdf_bytes)
  let m = res.metrics
  let missing_json : Array[Json] = Array(capacity=m.missing_codepoints.length())
  for cp in m.missing_codepoints {
    missing_json.push(@wire_common.i32_json(cp))
  }
  @wire_common.ok_json(
    Json::object({
      "outputSlot": @wire_common.i32_json(output_slot),
      "byteLength": @wire_common.i32_json(res.pdf_bytes.length()),
      "pageCount": @wire_common.i32_json(m.page_count),
      "vectorPathOps": @wire_common.i32_json(m.vector_path_ops),
      "vectorRectOps": @wire_common.i32_json(m.vector_rect_ops),
      "textDrawOps": @wire_common.i32_json(m.text_draw_ops),
      "imageXobjects": @wire_common.i32_json(m.image_xobjects),
      "extGstateCount": @wire_common.i32_json(m.ext_gstate_count),
      "shadingCount": @wire_common.i32_json(m.shading_count),
      "fullPageRasterFallbacks": @wire_common.i32_json(
        m.full_page_raster_fallbacks,
      ),
      "substitutedGlyphCount": @wire_common.i32_json(m.substituted_glyph_count),
      "missingCodepoints": Json::array(missing_json),
    }),
  )
}
