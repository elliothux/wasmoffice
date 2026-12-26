///|
pub(all) struct PdfSearchableExportResult {
  revision : Int32
  bytes : Bytes
  addedItems : Int32
  warnings : Array[String]
}

///|
fn ocr_format_real(value : Double) -> String {
  if value.is_nan() || value.is_inf() {
    return "0"
  }
  if (value - value.round()).abs() < 1.0e-6 {
    return value.round().to_int().to_string()
  }
  let scaled = (value * 10000.0).round() / 10000.0
  scaled.to_string()
}

///|
fn ocr_build_char_table(
  layers : Array[PdfOcrPageLayer],
) -> (Map[Char, Int32], Array[Char]) raise @failure.Failure {
  let map : Map[Char, Int32] = Map([])
  let list : Array[Char] = []
  fn register(ch : Char) -> Unit raise @failure.Failure {
    if map.contains(ch) {
      return
    }
    guard list.length() < 65535 else {
      @failure.reject(
        "limit-exceeded", "Searchable PDF OCR layer exceeds 65535 unique characters",
      )
    }
    let code = list.length() + 1
    map[ch] = code
    list.push(ch)
  }
  register(' ')
  for layer in layers {
    for item in layer.items {
      for ch in item.text {
        register(ch)
      }
    }
  }
  (map, list)
}

///|
fn ocr_build_tounicode_cmap(chars : Array[Char]) -> Bytes {
  let cmap = StringBuilder()
  cmap.write_string(
    "/CIDInit /ProcSet findresource begin\n12 dict begin\nbegincmap\n/CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def\n/CMapName /ODOCRCMap def\n/CMapType 2 def\n1 begincodespacerange\n<0000> <FFFF>\nendcodespacerange\n",
  )
  for start = 0; start < chars.length(); start = start + 100 {
    let end = (start + 100).min(chars.length())
    cmap.write_string("\{end - start} beginbfchar\n")
    for idx in start..<end {
      let code = idx + 1
      cmap.write_string(
        "<\{hex16(code)}> <\{unicode_hex(chars[idx].to_string())}>\n",
      )
    }
    cmap.write_string("endbfchar\n")
  }
  cmap.write_string(
    "endcmap\nCMapName currentdict /CMap defineresource pop\nend\nend\n",
  )
  @utf8.encode(cmap.to_string())
}

///|
fn ocr_encode_item_hex(
  text : String,
  char_map : Map[Char, Int32],
) -> (String, Int32) {
  let out = StringBuilder()
  let mut count = 0
  for ch in text {
    let code = char_map.get(ch).unwrap_or(1)
    out.write_string(hex16(code))
    count += 1
  }
  (out.to_string(), count)
}

///|
fn ocr_unique_font_key(existing : @syntax.PdfObject) -> String {
  for i in 0..<4096 {
    let candidate = "ODOCRF\{i}"
    if raw(existing, candidate) == @syntax.PdfNull {
      return candidate
    }
  }
  "ODOCRFFALLBACK"
}

///|
fn ocr_item_content_stream(
  items : Array[PdfOcrItem],
  font_key : String,
  char_map : Map[Char, Int32],
  wrap_pop : Bool,
) -> Bytes {
  let out = StringBuilder()
  if wrap_pop {
    out.write_string("Q\n")
  }
  out.write_string("q\nBT\n3 Tr\n/\{font_key} 1 Tf\n")
  for item in items {
    let uq = item.userQuad
    // userQuad is [tl, tr, br, bl] in PDF user space.
    let tlx = uq[0]
    let tly = uq[1]
    let brx = uq[4]
    let bry = uq[5]
    let blx = uq[6]
    let bly = uq[7]
    let (hex, count) = ocr_encode_item_hex(item.text, char_map)
    if count <= 0 {
      continue
    }
    // Nominal width per glyph in /DW 500 is 0.5 text-space units at 1 Tf.
    let adv = count.to_double() * 0.5
    let a = (brx - blx) / adv
    let b = (bry - bly) / adv
    let c = tlx - blx
    let d = tly - bly
    out.write_string(
      "\{ocr_format_real(a)} \{ocr_format_real(b)} \{ocr_format_real(c)} \{ocr_format_real(d)} \{ocr_format_real(blx)} \{ocr_format_real(bly)} Tm\n",
    )
    out.write_string("<\{hex}> Tj\n")
  }
  out.write_string("ET\nQ\n")
  @utf8.encode(out.to_string())
}

///|
/// Export a new searchable PDF copy with invisible (3 Tr) OCR text layers appended
/// via incremental update. Original images, CropBox, rotation, and session state
/// remain untouched. Rejects signed, certified, encrypted, or recovered PDFs.
pub fn PdfSession::export_searchable_pdf(
  self : PdfSession,
  revision : Int32,
) -> PdfSearchableExportResult raise @failure.Failure {
  self.check(revision)
  if self.permissions.signed || self.permissions.certified {
    @failure.reject(
      "protected-content", "Signed or certified PDF cannot export a searchable OCR copy",
    )
  }
  if self.permissions.encrypted {
    @failure.reject(
      "protected-content", "Encrypted PDF cannot export a searchable OCR copy",
    )
  }
  if !self.recoveryDiagnostics.is_empty() {
    @failure.reject(
      "protected-content", "Recovered PDF requires a clean baseline before exporting a searchable OCR copy",
    )
  }
  if self.generations.values().any(g => g != 0) {
    @failure.reject(
      "protected-content", "PDF with nonzero object generations cannot export a searchable OCR copy",
    )
  }
  let base_bytes = self.save(revision)
  if !self.ocr_has_active_items() {
    return {
      revision: self.revision,
      bytes: base_bytes,
      addedItems: 0,
      warnings: ["No active OCR items to embed"],
    }
  }
  pdf_bound(self.budget, () => {
    let xref_info = inspect_pdf_tail_xref(base_bytes, self.budget)
    let active_layers : Array[(SourcePage, PdfOcrPageLayer)] = []
    let mut added_items = 0
    for page in self.pages {
      if self.ocrLayers.get(page.id) is Some(layer) &&
        layer.revision == self.revision &&
        !layer.items.is_empty() {
        active_layers.push((page, layer))
        added_items += layer.items.length()
      }
    }
    let layer_only = active_layers.map(pair => pair.1)
    let (char_map, chars) = ocr_build_char_table(layer_only)
    let mut next_obj = xref_info.size
    for id, _ in self.generations {
      if id >= next_obj {
        next_obj = id + 1
      }
    }
    fn alloc() -> Int32 raise @failure.Failure {
      guard next_obj <= self.budget.objectNumber else {
        @failure.reject("limit-exceeded", "PDF object number budget exceeded")
      }
      let id = next_obj
      next_obj += 1
      id
    }
    let updates : Array[(Int32, @syntax.PdfObject)] = []
    let cmap_bytes = ocr_build_tounicode_cmap(chars)
    let cmap_num = alloc()
    updates.push(
      (
        cmap_num,
        stream(cmap_bytes, [("Length", @syntax.PdfInteger(cmap_bytes.length()))]),
      ),
    )
    let descriptor_num = alloc()
    updates.push(
      (
        descriptor_num,
        dict([
          ("Type", tag("FontDescriptor")),
          ("FontName", tag("Helvetica")),
          ("Flags", @syntax.PdfInteger(4)),
          (
            "FontBBox",
            @syntax.PdfArray([
              @syntax.PdfInteger(0),
              @syntax.PdfInteger(-200),
              @syntax.PdfInteger(1000),
              @syntax.PdfInteger(800),
            ]),
          ),
          ("ItalicAngle", @syntax.PdfInteger(0)),
          ("Ascent", @syntax.PdfInteger(800)),
          ("Descent", @syntax.PdfInteger(-200)),
          ("CapHeight", @syntax.PdfInteger(700)),
          ("StemV", @syntax.PdfInteger(80)),
        ]),
      ),
    )
    let cid_font_num = alloc()
    updates.push(
      (
        cid_font_num,
        dict([
          ("Type", tag("Font")),
          ("Subtype", tag("CIDFontType2")),
          ("BaseFont", tag("Helvetica")),
          (
            "CIDSystemInfo",
            dict([
              ("Registry", @syntax.PdfString(b"Adobe")),
              ("Ordering", @syntax.PdfString(b"Identity")),
              ("Supplement", @syntax.PdfInteger(0)),
            ]),
          ),
          ("FontDescriptor", @syntax.PdfIndirect(descriptor_num)),
          ("CIDToGIDMap", tag("Identity")),
          ("DW", @syntax.PdfInteger(500)),
        ]),
      ),
    )
    let type0_num = alloc()
    updates.push(
      (
        type0_num,
        dict([
          ("Type", tag("Font")),
          ("Subtype", tag("Type0")),
          ("BaseFont", tag("Helvetica")),
          ("Encoding", tag("Identity-H")),
          (
            "DescendantFonts",
            @syntax.PdfArray([@syntax.PdfIndirect(cid_font_num)]),
          ),
          ("ToUnicode", @syntax.PdfIndirect(cmap_num)),
        ]),
      ),
    )
    let base_session = if self.stateId == 0 {
      None
    } else {
      Some(PdfSession::open(base_bytes, self.budget))
    }
    defer (if base_session is Some(s) { s.close() })
    let doc = match base_session {
      Some(s) => s.document
      None => self.document
    }
    for (page, layer) in active_layers {
      let page_obj = resolve(doc, @syntax.PdfIndirect(page.number)).deep_copy()
      guard page_obj is PdfDictionary(_) else {
        @failure.reject("invalid-pdf", "PDF page object is not a dictionary")
      }
      let existing_res = get(doc, page_obj, "Resources")
      let res_obj = if existing_res is PdfDictionary(_) {
        existing_res.deep_copy()
      } else if page.resources is PdfDictionary(_) {
        page.resources.deep_copy()
      } else {
        dict([])
      }
      let existing_fonts = get(doc, res_obj, "Font")
      let font_dict = if existing_fonts is PdfDictionary(_) {
        existing_fonts.deep_copy()
      } else {
        dict([])
      }
      let font_key = ocr_unique_font_key(font_dict)
      let next_fonts = font_dict.with_entry(
        pdf_name(font_key),
        @syntax.PdfIndirect(type0_num),
      )
      let next_res = res_obj.with_entry(pdf_name("Font"), next_fonts)
      let existing_contents = page_contents(doc, page_obj)
      let has_existing = !existing_contents.is_empty()
      let next_contents : Array[@syntax.PdfObject] = []
      if has_existing {
        let save_num = alloc()
        let save_bytes = b"q\n"
        updates.push(
          (
            save_num,
            stream(save_bytes, [
              ("Length", @syntax.PdfInteger(save_bytes.length())),
            ]),
          ),
        )
        next_contents.push(@syntax.PdfIndirect(save_num))
        next_contents.append(existing_contents)
      }
      let ocr_stream_bytes = ocr_item_content_stream(
        layer.items,
        font_key,
        char_map,
        has_existing,
      )
      let ocr_stream_num = alloc()
      updates.push(
        (
          ocr_stream_num,
          stream(ocr_stream_bytes, [
            ("Length", @syntax.PdfInteger(ocr_stream_bytes.length())),
          ]),
        ),
      )
      next_contents.push(@syntax.PdfIndirect(ocr_stream_num))
      let updated_page = page_obj
        .with_entry(pdf_name("Resources"), next_res)
        .with_entry(pdf_name("Contents"), @syntax.PdfArray(next_contents))
      updates.push((page.number, updated_page))
    }
    let output = build_incremental_pdf_bytes(
      base_bytes,
      xref_info,
      updates,
      next_obj,
      self.budget,
    )
    guard output.length() <= self.budget.outputBytes else {
      @failure.reject("limit-exceeded", "Searchable PDF output exceeds budget")
    }
    {
      revision: self.revision,
      bytes: output,
      addedItems: added_items,
      warnings: [],
    }
  })
}
