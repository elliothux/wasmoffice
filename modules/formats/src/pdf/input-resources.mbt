///|
fn stream_bytes(
  document : @pdflite.PdfDocument,
  value : @syntax.PdfObject,
) -> Bytes raise {
  let source = resolve(document, value)
  guard source is PdfStreamObject(_) else {
    @failure.reject("invalid-pdf", "PDF content requires a stream")
  }
  let filter = get(document, source, "Filter")
  let hex = is_name(filter, "ASCIIHexDecode") ||
    is_name(filter, "AHx") ||
    (
      filter is PdfArray([PdfNameObject(name)]) &&
      (name == pdf_name("ASCIIHexDecode") || name == pdf_name("AHx"))
    )
  if hex {
    guard get(document, source, "DecodeParms") == @syntax.PdfNull else {
      @failure.reject("unsupported-pdf", "ASCIIHex DecodeParms are unsupported")
    }
    return ascii_hex_stream(source.deep_copy().stream_bytes())
  }
  guard filter == @syntax.PdfNull ||
    is_name(filter, "FlateDecode") ||
    is_name(filter, "Fl") ||
    (
      filter is PdfArray([PdfNameObject(name)]) &&
      (name == pdf_name("FlateDecode") || name == pdf_name("Fl"))
    ) else {
    @failure.reject("unsupported-pdf", "Unsupported PDF stream filter")
  }
  let parameters = get(document, source, "DecodeParms")
  let parameters = match parameters {
    PdfArray([single]) => resolve(document, single)
    _ => parameters
  }
  if filter == @syntax.PdfNull {
    return source.stream_bytes()
  }
  let predictor = get(document, parameters, "Predictor")
  if predictor == @syntax.PdfNull || integer(predictor) == 1 {
    // The decoder charges its output. Reading that output through the stream
    // accessors again would charge the same decoded bytes a second time.
    return @flate.pdf_flate_decode(source.stream_bytes())
  }
  {
    let columns = get(document, parameters, "Columns")
    let colors = get(document, parameters, "Colors")
    let bits = get(document, parameters, "BitsPerComponent")
    let columns = if columns == @syntax.PdfNull { 1 } else { integer(columns) }
    let colors = if colors == @syntax.PdfNull { 1 } else { integer(colors) }
    let bits = if bits == @syntax.PdfNull { 8 } else { integer(bits) }
    guard columns > 0 &&
      columns <= 4096 &&
      colors > 0 &&
      colors <= 4 &&
      [1, 2, 4, 8, 16].contains(bits) else {
      @failure.reject("limit-exceeded", "PDF predictor geometry exceeds budget")
    }
  }
  guard document.pdf_decode_stream(source)
    is PdfStreamObject({ data: StreamGot(bytes), .. }) else {
    @failure.reject("invalid-pdf", "PDF predictor did not return decoded bytes")
  }
  bytes
}

///|
fn ascii_hex_stream(source : Bytes) -> Bytes raise {
  let output : Array[Byte] = []
  let mut high = -1
  for byte in source {
    @pdfcore.sdk_check(1)
    let value = byte.to_int()
    if [0, 9, 10, 12, 13, 32].contains(value) {
      continue
    }
    if value == 62 {
      if high >= 0 {
        @pdfcore.sdk_decoded(1)
        output.push((high * 16).to_byte())
      }
      return Bytes::from_array(output)
    }
    let digit = if value >= 48 && value <= 57 {
      value - 48
    } else if (value | 32) >= 97 && (value | 32) <= 102 {
      (value | 32) - 87
    } else {
      @failure.reject("invalid-pdf", "Invalid ASCIIHex stream digit")
    }
    if high < 0 {
      high = digit
    } else {
      @pdfcore.sdk_decoded(1)
      output.push((high * 16 + digit).to_byte())
      high = -1
    }
  }
  @failure.reject("invalid-pdf", "ASCIIHex stream is missing its end marker")
}

///|
fn content_bytes(
  document : @pdflite.PdfDocument,
  value : @syntax.PdfObject,
) -> Bytes raise {
  match resolve(document, value) {
    PdfNull => b""
    PdfArray(items) => {
      let output : Array[Byte] = []
      for item in items {
        let bytes = stream_bytes(document, item)
        guard bytes.length() < 16777216 - output.length() else {
          @failure.reject("limit-exceeded", "PDF page content exceeds budget")
        }
        for byte in bytes {
          output.push(byte)
        }
        output.push(10)
      }
      Bytes::from_array(output)
    }
    _ => stream_bytes(document, value)
  }
}

///|
priv struct SourceFont {
  family : String
  font : @pdflite.PdfFont
  cff : @pdflite.SdkCffFont?
  cff2 : @pdflite.SdkCff2Font?
  cffByGid : Bool
  type1 : @pdflite.SdkType1Font?
  index : Int32?
  gidMap : Bytes?
  cid : Bool
  cmap : AdobeCMap?
  cmapName : String
  cidUnicode : AdobeCMap?
  substituted : Bool
  symbolic : Bool
  explicitUnicode : Bool
  unicodeMap : Map[Int32, String?]
  glyphs : Map[Int32, (String, Int32, UInt32)?]
}

///|
fn font_resource(
  document : @pdflite.PdfDocument,
  resources : @syntax.PdfObject,
  name : @pdfcore.PdfName,
  probe : @layout.TextProbe,
  supplied : @layout.TextProbe,
  profile : Map[String, String],
  diagnostics : Array[String],
) -> SourceFont raise {
  ignore(profile)
  let fonts = get(document, resources, "Font")
  let object = get(
    document,
    fonts,
    @utf8.decode_lossy(name.bytes())[1:].to_owned(),
  )
  guard object != @syntax.PdfNull else {
    @failure.reject("invalid-pdf", "Missing PDF font resource")
  }
  let (cmap_name, cmap) = if is_name(get(document, object, "Subtype"), "Type0") {
    let encoding = get(document, object, "Encoding")
    guard encoding is PdfNameObject(name) else {
      @failure.reject(
        "unsupported-pdf", "PDF composite encoding requires a supported predefined CMap",
      )
    }
    let name = @utf8.decode_lossy(name.bytes())[1:].to_owned()
    if name == "Identity-H" || name == "Identity-V" {
      (name, None)
    } else {
      guard adobe_cmap(name) is Some(cmap) && !name.has_prefix("Adobe-") else {
        @failure.reject(
          "unsupported-pdf",
          "Unknown predefined PDF CMap: " + name,
        )
      }
      (name, Some(cmap))
    }
  } else {
    ("", None)
  }
  // Validate font streams before the dependency's font parser consumes them.
  let true_type_programs : Map[Int32, Bytes] = Map([])
  for
    target in [object] +
    (match get(document, object, "DescendantFonts") {
      PdfArray(items) => items
      _ => []
    }) {
    let descriptor = get(document, target, "FontDescriptor")
    for key in ["FontFile", "FontFile2", "FontFile3"] {
      let stream = raw(descriptor, key)
      if key == "FontFile2" && stream is PdfIndirect(id) {
        if !true_type_programs.contains(id) {
          true_type_programs[id] = stream_bytes(document, stream)
        }
      } else if stream != @syntax.PdfNull {
        ignore(stream_bytes(document, stream))
      }
    }
    let unicode = raw(target, "ToUnicode")
    if unicode != @syntax.PdfNull {
      ignore(stream_bytes(document, unicode))
    }
  }
  let unicode = raw(object, "ToUnicode")
  if unicode != @syntax.PdfNull {
    ignore(stream_bytes(document, unicode))
  }
  let unicode_map : Map[Int32, String?] = Map([])
  if unicode != @syntax.PdfNull {
    let entries = document.parse_cmap(unicode).map catch { _ => [] }
    for (code, bytes) in entries {
      @pdfcore.sdk_check(1)
      // CMap definitions override earlier entries; ToUnicode also applies to standard 14 fonts.
      unicode_map[code] = try @utf16.decode(bytes, endianness=Big) catch {
        _ => None
      } noraise {
        text => if text.is_empty() { None } else { Some(text) }
      }
    }
  }
  let font = document.read_font(object)
  let cid = font is PdfFontCIDKeyed(_)
  let mut supported = is_name(get(document, object, "Subtype"), "TrueType")
  let mut gid_map : Bytes? = None
  let cid_unicode = if font is PdfFontCIDKeyed(composite) {
    guard get(document, object, "DescendantFonts") is PdfArray([descendant]) else {
      @failure.reject("unsupported-pdf", "PDF requires one descendant font")
    }
    let descendant = resolve(document, descendant)
    supported = is_name(get(document, descendant, "Subtype"), "CIDFontType2")
    let mapping = get(document, descendant, "CIDToGIDMap")
    if mapping != @syntax.PdfNull && !is_name(mapping, "Identity") {
      gid_map = Some(stream_bytes(document, mapping))
      guard gid_map.unwrap().length() % 2 == 0 else {
        @failure.reject("invalid-pdf", "Invalid CIDToGIDMap length")
      }
    }
    let system = composite.composite.cid_system_info
    let registry = @utf8.decode_lossy(system.registry)
    let ordering = @utf8.decode_lossy(system.ordering)
    if registry == "Adobe" &&
      ["GB1", "CNS1", "Japan1", "Korea1"].contains(ordering) {
      adobe_cmap("Adobe-" + ordering + "-UCS2")
    } else {
      None
    }
  } else {
    None
  }
  let program = match font.embedded_fontfile_number() {
    Some(id) => true_type_programs.get(id)
    None => None
  }
  let (cff_program, cff_by_gid) = match program {
    Some(bytes) if supported && cid && bytes.has_prefix(b"OTTO") =>
      (Some(bytes), true)
    _ => (embedded_cff_program(document, object, cid), false)
  }
  let cff2 = if cid && cff_program is Some(bytes) {
    @pdflite.SdkCff2Font::open(bytes)
  } else {
    None
  }
  let cff = if cff2 is None && cff_program is Some(bytes) {
    Some(
      @pdflite.SdkCffFont::new(
        bytes,
        cid,
        !cid && raw(object, "Encoding") == @syntax.PdfNull,
      ),
    )
  } else {
    None
  }
  let type1 = embedded_type1(document, object)
  let encoding = match cff {
    Some(value) => Some(value.encoding())
    None => type1.map(pair => pair.1)
  }
  let font = if encoding is Some(encoding) &&
    raw(object, "Encoding") == @syntax.PdfNull &&
    font is PdfFontSimple(simple) {
    @pdflite.PdfFontSimple({
      ..simple,
      encoding: @pdflite.PdfCustomEncoding(
        @pdflite.PdfImplicitInFontFile,
        encoding.map(pair => { code: pair.0, name: pair.1, }),
      ),
    })
  } else {
    font
  }
  let base = get(document, object, "BaseFont")
  let base = if base is PdfNameObject(name) {
    @utf8.decode_lossy(name.bytes())[1:].to_owned()
  } else {
    ""
  }
  let mut substituted = false
  let flags = get(document, get(document, object, "FontDescriptor"), "Flags")
  let symbolic = !cid &&
    raw(object, "Encoding") == @syntax.PdfNull &&
    flags != @syntax.PdfNull &&
    (integer(flags) & 4) != 0
  let index = if font is PdfFontSimple({ fonttype: PdfType3(data), .. }) {
    let transform = matrix(data.fontmatrix)
    ignore(transform.inverse())
    // shortcut: Type 3 uses horizontal metrics; extend placement for rotated font matrices.
    guard transform.b == 0 && transform.e == 0 else {
      @failure.reject(
        "unsupported-pdf", "Type 3 font advance requires a horizontal font matrix",
      )
    }
    None
  } else if cff is Some(_) || cff2 is Some(_) || type1 is Some(_) {
    None
  } else if supported && font.embedded_fontfile_number() is Some(id) {
    let identity = "pdf-font-\{id}"
    Some(
      if probe.font_info().any(font => font.identity == identity) {
        probe.font_index(identity)
      } else {
        let bytes = match program {
          Some(bytes) => bytes
          None => stream_bytes(document, @syntax.PdfIndirect(id))
        }
        probe.add_source_font(bytes, identity)
      },
    )
  } else if supplied.resolve_font_identity(base) is Some(identity) {
    substituted = true
    diagnostics.push("Explicit font substitution: " + base)
    let key = "pdf-substitute-" + identity
    Some(
      if probe.font_info().any(font => font.identity == key) {
        probe.font_index(key)
      } else {
        probe.add_font(supplied.font_bytes(supplied.font_index(identity)), key)
      },
    )
  } else {
    diagnostics.push(
      "Font cannot be displayed without a supported embedded or explicit substitute font: " +
      base,
    )
    None
  }
  {
    family: base,
    font,
    cff,
    cff2,
    cffByGid: cff_by_gid,
    type1: type1.map(pair => pair.0),
    index,
    gidMap: gid_map,
    cid,
    cmap,
    cmapName: cmap_name,
    cidUnicode: cid_unicode,
    substituted,
    symbolic,
    explicitUnicode: unicode != @syntax.PdfNull,
    unicodeMap: unicode_map,
    glyphs: Map([]),
  }
}

///|
fn SourceFont::cid_gid(self : SourceFont, code : Int32) -> Int32 {
  let code = self.cid_code(code)
  match self.gidMap {
    None => code
    Some(bytes) if code >= 0 && code < bytes.length() / 2 =>
      bytes[code * 2].to_int() * 256 + bytes[code * 2 + 1].to_int()
    Some(_) => 0
  }
}

///|
fn SourceFont::unicode(self : SourceFont, code : Int32) -> String? {
  match self.unicodeMap.get(code) {
    Some(value) => value
    None => {
      let value = if self.explicitUnicode {
        None
      } else if self.cid {
        let cid = self.cid_code(code)
        if cid == 0 {
          None
        } else if cmap_direct_unicode(self.cmapName, code) is Some(text) {
          Some(text)
        } else {
          self.cidUnicode.bind(cmap => cmap.text(cid.reinterpret_as_uint()))
        }
      } else {
        source_unicode(self.font, code)
      }
      self.unicodeMap[code] = value
      value
    }
  }
}

///|
fn source_unicode(font : @pdflite.PdfFont, code : Int32) -> String? {
  guard font.sdk_unicode(code) is Some(points) && !points.is_empty() else {
    return None
  }
  let text = StringBuilder()
  for value in points {
    guard value >= 0 &&
      value <= 0x10ffff &&
      !(value >= 0xd800 && value <= 0xdfff) else {
      return None
    }
    text.write_char(value.to_char().unwrap())
  }
  Some(text.to_string())
}

///|
fn encoded_font(font : @pdflite.PdfFont) -> @pdflite.PdfFont {
  match font {
    PdfFontSimple(simple) =>
      @pdflite.PdfFontSimple({
        ..simple,
        fontdescriptor: simple.fontdescriptor.map(d => { ..d, tounicode: None, }),
      })
    _ => font
  }
}

///|
fn pdf_text_string(object : @syntax.PdfObject) -> String raise @failure.Failure {
  guard object is PdfString(bytes) else {
    @failure.reject("invalid-pdf", "PDF text string is required")
  }
  if bytes.length() >= 2 && bytes[0:2] == b"\xfe\xff" {
    @utf16.decode(bytes[2:], endianness=Big) catch {
      _ => @failure.reject("invalid-pdf", "Malformed PDF UTF-16 string")
    }
  } else {
    @utf8.decode_lossy(
      @pdflite.pdf_utf8_of_pdfdocstring(bytes) catch {
        _ => @failure.reject("invalid-pdf", "Malformed PDFDocEncoding string")
      },
    )
  }
}
