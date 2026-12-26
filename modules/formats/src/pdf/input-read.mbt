///|
fn pdf_name(value : String) -> @pdfcore.PdfName {
  @pdfcore.pdf_name_of_bytes(@utf8.encode("/" + value))
}

///|
fn raw(object : @syntax.PdfObject, key : String) -> @syntax.PdfObject {
  object.lookup_immediate(pdf_name(key)).unwrap_or(@syntax.PdfNull)
}

///|
fn @syntax.PdfObject::with_entry(
  self : @syntax.PdfObject,
  name : @pdfcore.PdfName,
  value : @syntax.PdfObject,
) -> @syntax.PdfObject raise @failure.Failure {
  self.add_dict_entry(name, value) catch {
    _ => @failure.reject("invalid-pdf", "PDF dictionary is required")
  }
}

///|
fn resolve(
  document : @pdflite.PdfDocument,
  object : @syntax.PdfObject,
  dependencies? : Set[Int32],
) -> @syntax.PdfObject raise @failure.Failure {
  guard object is PdfIndirect(_) else { return object }
  let seen : Map[Int32, Bool] = Map([])
  let mut value = object
  while value is PdfIndirect(number) {
    guard seen.length() < 64 && !seen.contains(number) else {
      @failure.reject("invalid-pdf", "Cyclic or deep PDF reference")
    }
    seen[number] = true
    if dependencies is Some(dependencies) {
      dependencies.insert(number)
    }
    // All source and candidate references are checked before interpretation.
    value = document.lookup_object_or_null(number)
  }
  value
}

///|
fn get(
  document : @pdflite.PdfDocument,
  object : @syntax.PdfObject,
  key : String,
  dependencies? : Set[Int32],
) -> @syntax.PdfObject raise @failure.Failure {
  resolve(
    document,
    raw(resolve(document, object, dependencies?), key),
    dependencies?,
  )
}

///|
fn number(value : @syntax.PdfObject) -> Double raise @failure.Failure {
  bounded_number(value, 1000000000)
}

///|
fn bounded_number(
  value : @syntax.PdfObject,
  limit : Double,
) -> Double raise @failure.Failure {
  let result = match value {
    PdfInteger(v) => v.to_double()
    PdfReal(v) | PdfExactReal(v) => v
    _ => @failure.reject("invalid-pdf", "PDF number is required")
  }
  guard !result.is_nan() && !result.is_inf() && result.abs() <= limit else {
    @failure.reject("invalid-pdf", "PDF number exceeds coordinate budget")
  }
  result
}

///|
fn integer(value : @syntax.PdfObject) -> Int32 raise @failure.Failure {
  let n = number(value)
  guard n.to_int().to_double() == n else {
    @failure.reject("invalid-pdf", "PDF integer is required")
  }
  n.to_int()
}

///|
fn is_name(value : @syntax.PdfObject, name : String) -> Bool {
  value == @syntax.PdfNameObject(pdf_name(name))
}

///|
fn rectangle(
  value : @syntax.PdfObject,
  limit~ : Double = 1000000000,
) -> (Double, Double, Double, Double) raise @failure.Failure {
  guard value is PdfArray([a, b, c, d]) else {
    @failure.reject("invalid-pdf", "PDF rectangle is required")
  }
  let (x, y, r, t) = (
    bounded_number(a, limit),
    bounded_number(b, limit),
    bounded_number(c, limit),
    bounded_number(d, limit),
  )
  guard r != x && t != y else {
    @failure.reject("invalid-pdf", "PDF rectangle is empty")
  }
  (x.min(r), y.min(t), x.max(r), y.max(t))
}

///|
fn validate_value(
  has_number : (Int32) -> Bool,
  value : @syntax.PdfObject,
  depth : Int32,
  optional_missing~ : ((String, Int32) -> Bool)? = None,
) -> Unit raise {
  @pdfcore.sdk_depth(depth)
  match value {
    PdfIndirect(n) => {
      guard has_number(n) else {
        @failure.reject("invalid-pdf", "Dangling PDF reference")
      }
    }
    PdfArray(items) =>
      for item in items {
        validate_value(has_number, item, depth + 1, optional_missing~)
      }
    PdfDictionary(entries) =>
      for (name, item) in entries {
        if optional_missing is Some(report) &&
          item is PdfIndirect(id) &&
          !has_number(id) &&
          pdf_optional_reference(name) &&
          report(@utf8.decode_lossy(name.bytes())[1:].to_owned(), id) {
          continue
        }
        validate_value(has_number, item, depth + 1, optional_missing~)
      }
    PdfStreamObject(stream) => {
      guard raw(stream.dictionary, "F") == @syntax.PdfNull else {
        @failure.reject(
          "unsupported-pdf", "External PDF streams are unsupported",
        )
      }
      validate_value(
        has_number,
        stream.dictionary,
        depth + 1,
        optional_missing~,
      )
    }
    PdfReal(_) | PdfExactReal(_) => ignore(number(value))
    _ => ()
  }
}

///|
fn pdf_optional_reference(name : @pdfcore.PdfName) -> Bool {
  let bytes = name.bytes()
  bytes == b"/Metadata" ||
  bytes == b"/Thumb" ||
  bytes == b"/PieceInfo" ||
  bytes == b"/LastModified" ||
  bytes == b"/Annots" ||
  bytes == b"/Dests" ||
  bytes == b"/Info"
}

///|
priv struct PageTreeDependencies {
  objects : Set[Int32]
  mut nodes : Int32
}

///|
fn PageTreeDependencies::new() -> PageTreeDependencies {
  { objects: Set([]), nodes: 0, }
}

///|
fn read_pages(
  document : @pdflite.PdfDocument,
  generations : Map[Int32, Int32],
  budget : PdfBudget,
  dependencies? : PageTreeDependencies,
) -> Array[SourcePage] raise {
  let catalog = resolve(
    document,
    @syntax.PdfIndirect(document.root()),
    dependencies?=dependencies.map(entry => entry.objects),
  )
  read_page_tree(
    catalog,
    object => {
      resolve(
        document,
        object,
        dependencies?=dependencies.map(entry => entry.objects),
      )
    },
    id => generations.get(id).unwrap_or(0),
    budget,
    dependencies?,
  )
}

///|
fn read_page_tree(
  catalog : @syntax.PdfObject,
  resolve_object : (@syntax.PdfObject) -> @syntax.PdfObject raise,
  generation_of : (Int32) -> Int32,
  budget : PdfBudget,
  dependencies? : PageTreeDependencies,
) -> Array[SourcePage] raise {
  let pages : Array[SourcePage] = []
  let visited : Map[Int32, Bool] = Map([])
  fn lookup(
    object : @syntax.PdfObject,
    key : String,
  ) -> @syntax.PdfObject raise {
    resolve_object(raw(object, key))
  }
  fn walk(
    reference : @syntax.PdfObject,
    inherited : Map[String, @syntax.PdfObject],
    depth : Int32,
  ) -> Int32 raise {
    @pdfcore.sdk_depth(depth)
    if dependencies is Some(dependencies) {
      dependencies.nodes += 1
    }
    guard reference is PdfIndirect(id) && !visited.contains(id) else {
      @failure.reject("invalid-pdf", "PDF page tree is cyclic or not indirect")
    }
    visited[id] = true
    let object = resolve_object(reference)
    guard object is PdfDictionary(_) else {
      @failure.reject("invalid-pdf", "Invalid PDF page dictionary")
    }
    let effective = inherited.copy()
    for key in ["Resources", "MediaBox", "CropBox", "Rotate"] {
      let value = lookup(object, key)
      if value != @syntax.PdfNull {
        effective[key] = value
      }
    }
    if is_name(raw(object, "Type"), "Pages") {
      guard lookup(object, "Kids") is PdfArray(kids) else {
        @failure.reject("invalid-pdf", "PDF page tree requires Kids")
      }
      let mut count = 0
      for child in kids {
        count += walk(child, effective, depth + 1)
      }
      guard integer(lookup(object, "Count")) == count else {
        @failure.reject(
          "invalid-pdf", "PDF page count does not match page tree",
        )
      }
      count
    } else {
      guard is_name(raw(object, "Type"), "Page") &&
        pages.length() < budget.pages else {
        @failure.reject(
          "limit-exceeded", "Invalid PDF page or page budget exceeded",
        )
      }
      let media = effective.get("MediaBox").unwrap_or(@syntax.PdfNull)
      let (mx, my, mr, mt) = rectangle(media)
      let crop = effective.get("CropBox").unwrap_or(media)
      let (cx, cy, cr, ct) = rectangle(crop)
      let (x, y, r, t) = (cx.max(mx), cy.max(my), cr.min(mr), ct.min(mt))
      guard r > x && t > y else {
        @failure.reject("invalid-pdf", "CropBox does not intersect MediaBox")
      }
      let angle = integer(
        effective.get("Rotate").unwrap_or(@syntax.PdfInteger(0)),
      )
      guard angle % 90 == 0 else {
        @failure.reject(
          "invalid-pdf", "PDF rotation must be a multiple of 90 degrees",
        )
      }
      let rotate = (angle % 360 + 360) % 360
      let user_unit = lookup(object, "UserUnit")
      let unit = if user_unit == @syntax.PdfNull {
        1.0
      } else {
        number(user_unit)
      }
      let w = (r - x) * unit
      let h = (t - y) * unit
      guard unit > 0 && unit <= 75000 && w <= 14400 && h <= 14400 else {
        @failure.reject("limit-exceeded", "PDF page dimensions exceed budget")
      }
      let matrix : @layout.Matrix = match rotate {
        0 => { a: unit, b: 0, c: 0, d: -unit, e: -x * unit, f: t * unit, }
        90 => { a: 0, b: unit, c: unit, d: 0, e: -y * unit, f: -x * unit, }
        180 => { a: -unit, b: 0, c: 0, d: unit, e: r * unit, f: -y * unit, }
        _ => { a: 0, b: -unit, c: -unit, d: 0, e: t * unit, f: r * unit, }
      }
      ignore(matrix.inverse())
      let generation = generation_of(id)
      pages.push({
        number: id,
        generation,
        id: "\{id}:\{generation}",
        resources: effective
        .get("Resources")
        .unwrap_or(@syntax.PdfDictionary([])),
        media,
        crop,
        rotate,
        unit,
        width: if rotate % 180 == 0 {
          w
        } else {
          h
        },
        height: if rotate % 180 == 0 {
          h
        } else {
          w
        },
        matrix,
      })
      1
    }
  }
  ignore(walk(raw(catalog, "Pages"), Map([]), 0))
  guard !pages.is_empty() else {
    @failure.reject("invalid-pdf", "PDF has no pages")
  }
  pages
}

///|
/// Open the newest revision, keeping source objects separate from derived data.
pub fn PdfSession::open(
  bytes : Bytes,
  budget : PdfBudget,
  password~ : String? = None,
) -> PdfSession raise @failure.Failure {
  budget.validate(PdfBudget::default())
  guard bytes.length() <= budget.fileBytes else {
    @failure.reject("limit-exceeded", "PDF input exceeds budget")
  }
  pdf_bound(budget, () => {
    let user_password = password.map(password => {
      guard password.length() <= 127 else {
        @failure.reject("limit-exceeded", "PDF password exceeds budget")
      }
      let encoded = @pdflite.pdf_pdfdocstring_of_utf8(@utf8.encode(password))
      guard !encoded.has_prefix(b"\xfe\xff") else {
        @failure.reject(
          "pdf-password-required", "PDF password must use PDFDocEncoding",
        )
      }
      encoded
    })
    let user_password = user_password.map(bytes => bytes[:])
    let recovery : Array[String] = []
    let (document, owner_authenticated) = open_pdf_read_source(
      bytes[:],
      budget,
      user_password,
      recovery,
    )
    let encrypted = owner_authenticated || document.is_encrypted()
    let raw_p = pdf_encrypt_p_mask(document)
    let document = if !owner_authenticated && encrypted {
      guard document.decrypt_with_passwords(user_password~) is Some(decrypted) else {
        @failure.reject(
          "pdf-password-required", "PDF password is required or incorrect",
        )
      }
      decrypted.document
    } else {
      document
    }
    let (major, minor) = document.version()
    let header_v2 = major == 2 && minor == 0
    guard header_v2 || (major == 1 && minor >= 0 && minor <= 7) else {
      @failure.reject("unsupported-pdf", "Unsupported PDF header version")
    }
    guard document.object_count() <= budget.objects else {
      @failure.reject("limit-exceeded", "PDF object budget exceeded")
    }
    let generations : Map[Int32, Int32] = Map([])
    let mut reason = if encrypted { "Encrypted PDF is read-only" } else { "" }
    let mut signed = false
    let mut maximum = 0
    for (id, generation, value) in document.parsed_object_entries() {
      guard id > 0 && id <= budget.objectNumber else {
        @failure.reject("limit-exceeded", "PDF object number exceeds budget")
      }
      generations[id] = generation
      maximum = maximum.max(id)
      if generation != 0 {
        reason = "Nonzero object generations cannot be safely rewritten by the pinned writer"
      }
      if is_name(raw(value, "Type"), "Sig") ||
        is_name(raw(value, "FT"), "Sig") ||
        raw(value, "ByteRange") != @syntax.PdfNull {
        reason = "Signed PDF: signatures have not been verified; editing is protected"
        signed = true
      }
    }
    for (id, _, value) in document.parsed_object_entries() {
      validate_value(
        number => generations.contains(number),
        value,
        0,
        optional_missing=Some((key, number) => {
          if encrypted {
            false
          } else {
            recovery.push(
              "PDF object \{id} /\{key} refers to missing object \{number}",
            )
            true
          }
        }),
      )
    }
    let catalog = resolve(document, @syntax.PdfIndirect(document.root()))
    let catalog_version = get(document, catalog, "Version")
    let catalog_v2 = is_name(catalog_version, "2.0")
    guard catalog_version == @syntax.PdfNull ||
      catalog_v2 ||
      ["1.0", "1.1", "1.2", "1.3", "1.4", "1.5", "1.6", "1.7"].any(version => {
        is_name(catalog_version, version)
      }) else {
      @failure.reject("unsupported-pdf", "Unsupported PDF catalog version")
    }
    if reason.is_empty() && (header_v2 || catalog_v2) {
      reason = "PDF 2.0 is read-only"
    }
    let certified = raw(catalog, "Perms") != @syntax.PdfNull
    if certified {
      reason = "Certified PDF is protected; signatures have not been verified"
    }
    guard raw(document.trailer_dict(), "Encrypt") == @syntax.PdfNull else {
      @failure.reject("unsupported-pdf", "Encrypted PDF is unsupported")
    }
    let permissions = pdf_parse_permissions(
      document,
      encrypted,
      p_mask=raw_p,
      certified~,
      signed~,
    )
    let page_dependencies = PageTreeDependencies::new()
    let pages = read_pages(
      document,
      generations,
      budget,
      dependencies=page_dependencies,
    )
    PdfSession::from_source(
      document,
      bytes,
      budget,
      generations,
      pages,
      maximum + 1,
      if recovery.is_empty() {
        reason
      } else if recovery.length() == 1 && recovery[0] == PdfRecoveredXrefReason {
        PdfRecoveredXrefReason
      } else {
        PdfRecoveredSourceReason
      },
      permissions~,
      recovery~,
      page_dependencies~,
    )
  })
}

///|
pub fn PdfSession::open_range_recovery(
  bytes : Bytes,
  budget : PdfBudget,
) -> PdfSession raise @failure.Failure {
  let candidate = PdfSession::open(bytes, budget)
  if candidate.readOnlyReason.is_empty() {
    candidate.readOnlyReason = "PDF range index failed integrity validation; editing is protected"
  }
  candidate
}

///|
fn PdfSession::from_source(
  document : @pdflite.PdfDocument,
  original : Bytes,
  budget : PdfBudget,
  generations : Map[Int32, Int32],
  pages : Array[SourcePage],
  next_object : Int32,
  reason : String,
  permissions~ : PdfPermissions = PdfPermissions::unencrypted(),
  ranged~ : PdfRangeDocument? = None,
  page_dependencies~ : PageTreeDependencies = PageTreeDependencies::new(),
  recovery~ : Array[String] = [],
) -> PdfSession {
  {
    document,
    original,
    ranged,
    budget,
    generations,
    pages,
    page_dependencies,
    revision: 0,
    layoutId: 0,
    display: None,
    views: Map([]),
    searchCache: Map([]),
    encodedDisplay: None,
    baseDisplay: None,
    overlayIndex: PdfOverlayIndex::new(),
    editView: None,
    current: pages[0].id,
    selection: (0, 0),
    textRange: None,
    nextObject: next_object,
    stateId: 0,
    nextState: 1,
    undo: [],
    redo: [],
    historyBytes: 0,
    readOnlyReason: reason,
    permissions,
    recoveryDiagnostics: recovery,
    sourceWritesChecked: false,
    ocrLayers: Map([]),
    pendingSign: None,
    nextSignRequest: 1,
    closed: false,
  }
}
