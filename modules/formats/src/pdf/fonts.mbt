///|
priv struct Cid {
  glyph : Int32
  text : String
}

///|
priv struct FontSubset {
  codes : Map[String, Int32]
  cids : Array[Cid]
  remap : @subsetter.GlyphRemapper
}

///|
priv struct PdfInstalledFont {
  object_id : Int32?
  is_cff1_cid : Bool
  is_bitmap_only : Bool
  code_for : Map[String, Int32]
  primary_text_by_cid : Map[Int32, String]
}

///|
fn glyph_text(run : @layout.PositionedRun, index : Int32) -> String {
  let cluster = run.glyphs[index].cluster
  if index > 0 && run.glyphs[index - 1].cluster == cluster {
    return ""
  }
  let mut end = run.text.length()
  for glyph in run.glyphs {
    if glyph.cluster > cluster {
      end = end.min(glyph.cluster)
    }
  }
  run.text[cluster:end]
  .to_owned()
  .replace_all(old="\u000b", new="")
  .replace_all(old="\u000c", new="")
}

///|
fn cid_key(glyph : Int32, text : String) -> String {
  "\{glyph}:\{text}"
}

///|
fn collect_fonts(
  layout : @layout.PositionedDocument,
) -> Map[Int32, FontSubset] raise @failure.Failure {
  let fonts : Map[Int32, FontSubset] = Map([])
  for page in layout.pages {
    for primitive in page.primitives {
      guard primitive is Text(line) else { continue }
      for run in line.runs {
        for index, glyph in run.glyphs {
          let subset = fonts.get_or_init(glyph.font, () => {
            codes: Map([]),
            cids: [{ glyph: 0, text: "", }],
            remap: @subsetter.GlyphRemapper::new(),
          })
          let text = glyph_text(run, index)
          let key = cid_key(glyph.id.reinterpret_as_int(), text)
          if subset.codes.get(key) is None {
            guard subset.cids.length() < 65536 else {
              @failure.reject("limit-exceeded", "PDF CID budget exceeded")
            }
            subset.codes[key] = subset.cids.length()
            subset.cids.push({ glyph: glyph.id.reinterpret_as_int(), text, })
            ignore(subset.remap.remap(glyph.id.reinterpret_as_int()))
          }
        }
      }
    }
  }
  fonts
}

///|
fn build_to_unicode_cmap(entries : Array[(Int32, String)]) -> Bytes {
  let cmap = StringBuilder()
  cmap.write_string(
    "/CIDInit /ProcSet findresource begin\n12 dict begin\nbegincmap\n/CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def\n/CMapName /ODUnicode def\n/CMapType 2 def\n1 begincodespacerange\n<0000> <FFFF>\nendcodespacerange\n",
  )
  for start = 0; start < entries.length(); start = start + 100 {
    let end = (start + 100).min(entries.length())
    cmap <+ "\{end - start} beginbfchar\n"
    for idx in start..<end {
      let (code, text) = entries[idx]
      cmap <+ "<\{hex16(code)}> <\{unicode_hex(text)}>\n"
    }
    cmap.write_string("endbfchar\n")
  }
  cmap.write_string(
    "endcmap\nCMapName currentdict /CMap defineresource pop\nend\nend\n",
  )
  @utf8.encode(cmap.to_string())
}

///|
fn pdf_var_coords(
  design_coords : Array[@fonts.AxisCoord],
) -> Array[(@subsetter.Tag, Float)] raise @failure.Failure {
  let out : Array[(@subsetter.Tag, Float)] = []
  for coord in design_coords {
    guard @subsetter.Tag::from_str(coord.tag) is Some(tag) else {
      @failure.reject(
        "unsupported-font-export",
        "Invalid variation axis tag: " + coord.tag,
      )
    }
    out.push((tag, Float::from_double(coord.value)))
  }
  out
}

///|
fn push_dedup_diag(list : Array[String], code : String) -> Unit {
  if !list.contains(code) {
    list.push(code)
  }
}

///|
fn build_font_descriptor(
  document : @pdflite.PdfDocument,
  base : String,
  info : @layout.FontInfo,
  font_file_key : String,
  font_file_obj : Int32,
) -> Int32 {
  document.add_object(
    dict([
      ("Type", tag("FontDescriptor")),
      ("FontName", tag(base)),
      ("Flags", @syntax.PdfInteger(4)),
      (
        "FontBBox",
        @syntax.PdfArray(
          info.bbox.map(value => {
            @syntax.PdfReal(value.to_double() * 1000 / info.upem.to_double())
          }),
        ),
      ),
      ("ItalicAngle", @syntax.PdfReal(info.italicAngle)),
      (
        "Ascent",
        @syntax.PdfReal(info.ascent.to_double() * 1000 / info.upem.to_double()),
      ),
      (
        "Descent",
        @syntax.PdfReal(
          -info.descent.to_double() * 1000 / info.upem.to_double(),
        ),
      ),
      (
        "CapHeight",
        @syntax.PdfReal(
          info.capHeight.to_double() * 1000 / info.upem.to_double(),
        ),
      ),
      ("StemV", @syntax.PdfInteger(80)),
      (font_file_key, @syntax.PdfIndirect(font_file_obj)),
    ]),
  )
}

///|
fn install_type0_font(
  document : @pdflite.PdfDocument,
  base : String,
  subtype : String,
  descriptor : Int32,
  gid_map : Int32?,
  widths_array : @syntax.PdfObject,
  cmap_entries : Array[(Int32, String)],
) -> Int32 {
  let descendant_fields : Array[(String, @syntax.PdfObject)] = [
    ("Type", tag("Font")),
    ("Subtype", tag(subtype)),
    ("BaseFont", tag(base)),
    (
      "CIDSystemInfo",
      dict([
        ("Registry", @syntax.PdfString(b"Adobe")),
        ("Ordering", @syntax.PdfString(b"Identity")),
        ("Supplement", @syntax.PdfInteger(0)),
      ]),
    ),
    ("FontDescriptor", @syntax.PdfIndirect(descriptor)),
    ("DW", @syntax.PdfInteger(1000)),
    ("W", widths_array),
  ]
  if gid_map is Some(map_obj) {
    descendant_fields.push(("CIDToGIDMap", @syntax.PdfIndirect(map_obj)))
  }
  let descendant = document.add_object(dict(descendant_fields))
  let unicode = document.add_object(
    stream(build_to_unicode_cmap(cmap_entries), []),
  )
  document.add_object(
    dict([
      ("Type", tag("Font")),
      ("Subtype", tag("Type0")),
      ("BaseFont", tag(base)),
      ("Encoding", tag("Identity-H")),
      ("DescendantFonts", @syntax.PdfArray([@syntax.PdfIndirect(descendant)])),
      ("ToUnicode", @syntax.PdfIndirect(unicode)),
    ]),
  )
}

///|
fn install_font(
  document : @pdflite.PdfDocument,
  subset : FontSubset,
  source : Bytes,
  index : Int32,
  info : @layout.FontInfo,
  widths : Array[Double],
  clean_fonts~ : Bool,
  probe~ : @layout.TextProbe,
  source_license? : @fonts.FontPermissions,
  host_policy? : @fonts.FontPermissions,
  strict_fonts~ : Bool = true,
  diagnostics : Array[String],
) -> PdfInstalledFont raise {
  let mode = match
    pdf_font_export_mode(
      source,
      info.face,
      clean_fonts~,
      source_license?,
      host_policy?,
    ) {
    Ok(mode) => mode
    Err((code, msg)) => {
      push_dedup_diag(diagnostics, code)
      if strict_fonts {
        @failure.reject(code, msg)
      }
      return {
        object_id: None,
        is_cff1_cid: false,
        is_bitmap_only: false,
        code_for: Map([]),
        primary_text_by_cid: Map([]),
      }
    }
  }
  let base = "ODAAAA+Font\{index}"
  match mode {
    BitmapOnly(read_only~) => {
      if read_only {
        push_dedup_diag(diagnostics, "font-read-only-embed")
      }
      {
        object_id: None,
        is_cff1_cid: false,
        is_bitmap_only: true,
        code_for: Map([]),
        primary_text_by_cid: Map([]),
      }
    }
    SubsetCff1(face_index~, read_only~) => {
      if read_only {
        push_dedup_diag(diagnostics, "font-read-only-embed")
      }
      let subsetted = @subsetter.subset(source, face_index, subset.remap) catch {
        _ =>
          @failure.reject(
            "unsupported-font-export", "CFF1 font subsetting failed",
          )
      }
      guard font_table(subsetted, 0x43464620U) is Some(cff_bytes) else {
        @failure.reject(
          "unsupported-font-export", "Subsetted CFF1 font is missing CFF table",
        )
      }
      let file = document.add_object(
        stream(cff_bytes, [("Subtype", tag("CIDFontType0C"))]),
      )
      let descriptor = build_font_descriptor(
        document, base, info, "FontFile3", file,
      )
      // pdflite rewrites CFF1 charset so each glyph's CID equals its remapped GID.
      let remapped = subset.remap.remapped_gids()
      let cff_widths : Array[@syntax.PdfObject] = []
      for old_gid in remapped {
        cff_widths.push(
          @syntax.PdfReal(
            probe.glyph_width(index, old_gid.reinterpret_as_uint()),
          ),
        )
      }
      let code_for : Map[String, Int32] = Map([])
      let primary_text_by_cid : Map[Int32, String] = Map([])
      for cid_entry in subset.cids {
        let new_gid = subset.remap.get(cid_entry.glyph).unwrap_or(0)
        let key = cid_key(cid_entry.glyph, cid_entry.text)
        code_for[key] = new_gid
        if new_gid > 0 &&
          !cid_entry.text.is_empty() &&
          !primary_text_by_cid.contains(new_gid) {
          primary_text_by_cid[new_gid] = cid_entry.text
        }
      }
      let cmap_entries : Array[(Int32, String)] = []
      for new_gid in 1..<remapped.length() {
        if primary_text_by_cid.get(new_gid) is Some(text) {
          cmap_entries.push((new_gid, text))
        }
      }
      let obj_id = install_type0_font(
        document,
        base,
        "CIDFontType0",
        descriptor,
        None,
        @syntax.PdfArray([@syntax.PdfInteger(0), @syntax.PdfArray(cff_widths)]),
        cmap_entries,
      )
      {
        object_id: Some(obj_id),
        is_cff1_cid: true,
        is_bitmap_only: false,
        code_for,
        primary_text_by_cid,
      }
    }
    FullSingleFaceCff1(read_only~) => {
      if read_only {
        push_dedup_diag(diagnostics, "font-read-only-embed")
      }
      guard face_table_bytes(source, info.face, "CFF ") is Some(cff_bytes) else {
        @failure.reject(
          "unsupported-font-export", "Single-face CFF1 font is missing CFF table",
        )
      }
      let file = document.add_object(
        stream(cff_bytes, [("Subtype", tag("CIDFontType0C"))]),
      )
      let descriptor = build_font_descriptor(
        document, base, info, "FontFile3", file,
      )
      let code_for : Map[String, Int32] = Map([])
      let primary_text_by_cid : Map[Int32, String] = Map([])
      let sparse_widths : Array[@syntax.PdfObject] = []
      let seen_gid : Map[Int32, Bool] = Map([])
      for cid_entry in subset.cids {
        let gid = cid_entry.glyph
        let key = cid_key(gid, cid_entry.text)
        code_for[key] = gid
        if gid > 0 &&
          !cid_entry.text.is_empty() &&
          !primary_text_by_cid.contains(gid) {
          primary_text_by_cid[gid] = cid_entry.text
        }
        if !seen_gid.contains(gid) {
          seen_gid[gid] = true
          sparse_widths.push(@syntax.PdfInteger(gid))
          sparse_widths.push(
            @syntax.PdfArray([
              @syntax.PdfReal(
                probe.glyph_width(index, gid.reinterpret_as_uint()),
              ),
            ]),
          )
        }
      }
      let cmap_entries : Array[(Int32, String)] = []
      for cid_val, text in primary_text_by_cid {
        cmap_entries.push((cid_val, text))
      }
      cmap_entries.sort_by((a, b) => a.0.compare(b.0))
      let obj_id = install_type0_font(
        document,
        base,
        "CIDFontType0",
        descriptor,
        None,
        @syntax.PdfArray(sparse_widths),
        cmap_entries,
      )
      {
        object_id: Some(obj_id),
        is_cff1_cid: true,
        is_bitmap_only: false,
        code_for,
        primary_text_by_cid,
      }
    }
    FullSingleFaceTrueType(read_only~) => {
      if read_only {
        push_dedup_diag(diagnostics, "font-read-only-embed")
      }
      // Embed complete single-face bytes without subsetting, preserving original OS/2.fsType and GIDs.
      let file = document.add_object(
        stream(source, [("Length1", @syntax.PdfInteger(source.length()))]),
      )
      let descriptor = build_font_descriptor(
        document, base, info, "FontFile2", file,
      )
      let mapping : Array[Byte] = []
      for cid in subset.cids {
        let gid = cid.glyph
        mapping.push((gid >> 8).to_byte())
        mapping.push((gid & 255).to_byte())
      }
      let gid_map = document.add_object(stream(Bytes::from_array(mapping), []))
      let cmap_entries : Array[(Int32, String)] = []
      for code in 1..<subset.cids.length() {
        cmap_entries.push((code, subset.cids[code].text))
      }
      let obj_id = install_type0_font(
        document,
        base,
        "CIDFontType2",
        descriptor,
        Some(gid_map),
        @syntax.PdfArray([
          @syntax.PdfInteger(0),
          @syntax.PdfArray(widths.map(width => @syntax.PdfReal(width))),
        ]),
        cmap_entries,
      )
      {
        object_id: Some(obj_id),
        is_cff1_cid: false,
        is_bitmap_only: false,
        code_for: subset.codes,
        primary_text_by_cid: Map([]),
      }
    }
    SubsetTrueType(face_index~, read_only~, is_cff2~) => {
      if read_only {
        push_dedup_diag(diagnostics, "font-read-only-embed")
      }
      let bytes = if clean_fonts {
        clean_font(subset, source, index, info, probe)
      } else {
        let design_coords = probe.font_design_coords(index)
        let subsetted = if !design_coords.is_empty() || is_cff2 {
          let var_coords = pdf_var_coords(design_coords)
          @subsetter.subset_with_variations(
            source,
            face_index,
            var_coords[:],
            subset.remap,
          ) catch {
            _ =>
              @failure.reject(
                "unsupported-font-export", "Variable/CFF2 font subsetting failed",
              )
          }
        } else {
          @subsetter.subset(source, face_index, subset.remap) catch {
            _ => raise @pdfcore.HardError("TrueType font subsetting failed")
          }
        }
        subset_font_policy(subsetted, source, face_index~)
      }
      let file = document.add_object(
        stream(bytes, [("Length1", @syntax.PdfInteger(bytes.length()))]),
      )
      let descriptor = build_font_descriptor(
        document, base, info, "FontFile2", file,
      )
      let mapping : Array[Byte] = []
      for cid in subset.cids {
        let gid = subset.remap.get(cid.glyph).unwrap_or(0)
        mapping.push((gid >> 8).to_byte())
        mapping.push((gid & 255).to_byte())
      }
      let gid_map = document.add_object(stream(Bytes::from_array(mapping), []))
      let cmap_entries : Array[(Int32, String)] = []
      for code in 1..<subset.cids.length() {
        cmap_entries.push((code, subset.cids[code].text))
      }
      let obj_id = install_type0_font(
        document,
        base,
        "CIDFontType2",
        descriptor,
        Some(gid_map),
        @syntax.PdfArray([
          @syntax.PdfInteger(0),
          @syntax.PdfArray(widths.map(width => @syntax.PdfReal(width))),
        ]),
        cmap_entries,
      )
      {
        object_id: Some(obj_id),
        is_cff1_cid: false,
        is_bitmap_only: false,
        code_for: subset.codes,
        primary_text_by_cid: Map([]),
      }
    }
  }
}
