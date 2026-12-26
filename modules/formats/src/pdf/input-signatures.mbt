///|
const SigMaxDepth : Int32 = 64

///|
const SigMaxVisitedObjects : Int32 = 4096

///|
const SigMaxEntries : Int32 = 256

///|
pub const SigMaxMaterialBytes : Int32 = 16777216

///|
pub(all) struct PdfSignatureEntry {
  id : String
  index : Int32
  kind : String
  fieldName : String
  pageId : String?
  rect : Array[Double]?
  filter : String?
  subFilter : String?
  name : String?
  signingReason : String?
  location : String?
  signingTime : String?
  byteRange : Array[Int32]?
  contentsLength : Int32
  coveredLength : Int32
  coversFullDocument : Bool
  incrementalUpdatesAfter : Bool
  uncoveredTailBytes : Int32
  permissionLevel : String
  hasDocMdp : Bool
  docMdpP : Int32?
  hasFieldMdp : Bool
  fieldMdpAction : String?
  hasPermsRef : Bool
  structureStatus : String
  reason : String
  objectNumber : Int32
}

///|
pub(all) struct PdfSignatureReport {
  revision : Int32
  fileSize : Int32
  sourceDigest : String
  hasUnsavedEdits : Bool
  encrypted : Bool
  certified : Bool
  hasSignature : Bool
  signatures : Array[PdfSignatureEntry]
  warnings : Array[String]
}

///|
pub(all) struct PdfSignatureMaterial {
  signatureId : String
  index : Int32
  filter : String?
  subFilter : String?
  name : String?
  signingReason : String?
  location : String?
  signingTime : String?
  byteRange : Array[Int32]
  coveredLength : Int32
  coversFullDocument : Bool
  incrementalUpdatesAfter : Bool
  permissionLevel : String
  structureStatus : String
  reason : String
  digestSha256 : String
  digestOnly : Bool
  contentsBytes : Bytes
  signedDataBytes : Bytes
}

///|
fn PdfSession::inspect_signatures_internal(
  self : PdfSession,
) -> (PdfSignatureReport, Map[String, Int32]) raise @failure.Failure {
  let document = self.document
  let (file_size, read_slice, source_digest, has_full_bytes) = self.sig_source_access()
  let entries : Array[PdfSignatureEntry] = []
  let value_obj_map : Map[String, Int32] = Map([])
  let warnings : Array[String] = []
  let seen_objects : Set[Int32] = Set([])
  let visited_fields : Set[Int32] = Set([])
  let widget_pages : Map[Int32, SourcePage] = Map([])
  let page_annots : Array[(SourcePage, Int32, @syntax.PdfObject)] = []
  for page in self.pages {
    let page_obj = resolve(document, @syntax.PdfIndirect(page.number)) catch {
      _ => continue
    }
    let refs = annotation_refs(document, page_obj) catch { _ => [] }
    for reference in refs {
      match reference {
        PdfIndirect(id) => {
          widget_pages[id] = page
          let obj = resolve(document, reference) catch { _ => continue }
          page_annots.push((page, id, obj))
        }
        direct => page_annots.push((page, -1, direct))
      }
    }
  }
  let catalog = resolve(document, @syntax.PdfIndirect(document.root()))
  let perms_obj = get(document, catalog, "Perms") catch { _ => @syntax.PdfNull }
  let perms_docmdp_ref = if perms_obj is PdfDictionary(_) {
    raw(perms_obj, "DocMDP")
  } else {
    @syntax.PdfNull
  }
  let perms_docmdp_num = match perms_docmdp_ref {
    PdfIndirect(n) => Some(n)
    _ => None
  }
  let certified = perms_obj != @syntax.PdfNull
  if self.stateId != 0 {
    warnings.push(
      "Document has unsaved in-memory edits; coverage reflects the last opened source bytes",
    )
  }
  fn check_entry_limit() -> Unit raise @failure.Failure {
    guard entries.length() < SigMaxEntries else {
      @failure.reject(
        "limit-exceeded", "PDF signature entry count exceeds budget",
      )
    }
  }
  fn push_digital_sig(
    field_name : String,
    field_obj_num : Int32,
    sig_obj_num : Int32,
    sig_dict : @syntax.PdfObject,
    page_opt : SourcePage?,
    widget_opt : @syntax.PdfObject?,
  ) -> Unit raise @failure.Failure {
    check_entry_limit()
    let obj_key = if sig_obj_num > 0 { sig_obj_num } else { field_obj_num }
    let gen = self.generations.get(obj_key).unwrap_or(0)
    let id = if obj_key > 0 {
      "sig-\{obj_key}:\{gen}"
    } else {
      "sig-inline-\{entries.length()}"
    }
    let filter = sig_name_string(
      get(document, sig_dict, "Filter") catch {
        _ => @syntax.PdfNull
      },
    )
    let sub_filter = sig_name_string(
      get(document, sig_dict, "SubFilter") catch {
        _ => @syntax.PdfNull
      },
    )
    let name = sig_opt_text(
      get(document, sig_dict, "Name") catch {
        _ => @syntax.PdfNull
      },
    )
    let signing_reason = sig_opt_text(
      get(document, sig_dict, "Reason") catch {
        _ => @syntax.PdfNull
      },
    )
    let location = sig_opt_text(
      get(document, sig_dict, "Location") catch {
        _ => @syntax.PdfNull
      },
    )
    let signing_time = sig_opt_text(
      get(document, sig_dict, "M") catch {
        _ => @syntax.PdfNull
      },
    )
    let contents_obj = get(document, sig_dict, "Contents") catch {
      _ => @syntax.PdfNull
    }
    let parsed_contents : Bytes? = match contents_obj {
      PdfString(bytes) => Some(bytes)
      _ => None
    }
    let byte_range_obj = get(document, sig_dict, "ByteRange") catch {
      _ => @syntax.PdfNull
    }
    let (parsed_range, range_err) = sig_parse_byte_range(byte_range_obj)
    let (has_doc_mdp, doc_mdp_p, has_field_mdp, field_mdp_action) = sig_parse_references(
      document, sig_dict,
    )
    let has_perms_ref = perms_docmdp_num is Some(n) && n == sig_obj_num
    let permission_level = if has_doc_mdp {
      match doc_mdp_p {
        Some(p) => sig_permission_of_p(p)
        None => "unknown"
      }
    } else if has_perms_ref {
      "unknown"
    } else {
      "unrestricted"
    }
    let (
      status,
      reason,
      contents_len,
      covered_len,
      covers_full,
      inc_after,
      tail_bytes,
    ) = if !has_full_bytes && self.ranged is None {
      (
        "unknown", "Source bytes unavailable for ByteRange verification", 0, 0, false,
        false, 0,
      )
    } else if parsed_range is None {
      (
        "invalid",
        range_err,
        parsed_contents.map(b => b.length()).unwrap_or(0),
        0,
        false,
        false,
        0,
      )
    } else if parsed_contents is None {
      (
        "invalid", "Signature dictionary is missing /Contents string", 0, 0, false,
        false, 0,
      )
    } else {
      let range = parsed_range.unwrap()
      let (ok, raw_len, gap_err) = sig_verify_raw_gap(
        read_slice, file_size, range, parsed_contents,
      )
      if !ok {
        ("invalid", gap_err, raw_len, 0, false, false, 0)
      } else {
        let covered = range[1] + range[3]
        let end_off = range[2].to_int64() + range[3].to_int64()
        let full = end_off == file_size.to_int64()
        let tail = (file_size.to_int64() - end_off).to_int()
        let status = if self.permissions.encrypted {
          "unknown"
        } else {
          "valid"
        }
        let msg = if self.permissions.encrypted {
          "Encrypted PDF signature bytes cannot be verified without decryption baseline"
        } else {
          ""
        }
        (status, msg, raw_len, covered, full, !full, tail)
      }
    }
    let rect = match (page_opt, widget_opt) {
      (Some(page), Some(w)) => sig_display_rect(document, page, w)
      _ => None
    }
    value_obj_map[id] = sig_obj_num
    entries.push({
      id,
      index: entries.length(),
      kind: "digital-signature",
      fieldName: field_name,
      pageId: page_opt.map(p => p.id),
      rect,
      filter,
      subFilter: sub_filter,
      name,
      signingReason: signing_reason,
      location,
      signingTime: signing_time,
      byteRange: parsed_range,
      contentsLength: contents_len,
      coveredLength: covered_len,
      coversFullDocument: covers_full,
      incrementalUpdatesAfter: inc_after,
      uncoveredTailBytes: tail_bytes,
      permissionLevel: permission_level,
      hasDocMdp: has_doc_mdp,
      docMdpP: doc_mdp_p,
      hasFieldMdp: has_field_mdp,
      fieldMdpAction: field_mdp_action,
      hasPermsRef: has_perms_ref,
      structureStatus: status,
      reason,
      objectNumber: obj_key,
    })
  }
  fn walk_field(
    reference : @syntax.PdfObject,
    inherited_ft : @syntax.PdfObject,
    prefix : String,
    depth : Int32,
  ) -> Unit raise @failure.Failure {
    guard depth < SigMaxDepth else {
      @failure.reject(
        "limit-exceeded", "Signature field traversal exceeded recursion depth",
      )
    }
    let obj_num = match reference {
      PdfIndirect(id) => {
        guard !visited_fields.contains(id) &&
          visited_fields.length() < SigMaxVisitedObjects else {
          @failure.reject(
            "limit-exceeded", "Signature field traversal exceeded object limit or detected cycle",
          )
        }
        visited_fields.insert(id)
        id
      }
      _ => -1
    }
    let obj = resolve(document, reference)
    guard obj is PdfDictionary(_) else { return }
    let local_ft = get(document, obj, "FT") catch { _ => @syntax.PdfNull }
    let ft = if local_ft != @syntax.PdfNull { local_ft } else { inherited_ft }
    let partial = sig_opt_text(
      get(document, obj, "T") catch {
        _ => @syntax.PdfNull
      },
    )
    let name = match partial {
      Some(t) if !t.is_empty() =>
        if prefix.is_empty() {
          t
        } else {
          prefix + "." + t
        }
      _ => prefix
    }
    let kids = get(document, obj, "Kids") catch { _ => @syntax.PdfNull }
    if is_name(ft, "Sig") {
      if obj_num > 0 {
        seen_objects.insert(obj_num)
      }
      let mut page_opt = if obj_num > 0 {
        widget_pages.get(obj_num)
      } else {
        None
      }
      let mut widget_opt : @syntax.PdfObject? = if raw(obj, "Rect") !=
        @syntax.PdfNull {
        Some(obj)
      } else {
        None
      }
      if kids is PdfArray(kid_list) {
        for kid in kid_list {
          if kid is PdfIndirect(kid_id) {
            seen_objects.insert(kid_id)
            if page_opt is None && widget_pages.get(kid_id) is Some(p) {
              page_opt = Some(p)
            }
            if widget_opt is None {
              let kobj = resolve(document, kid) catch { _ => @syntax.PdfNull }
              if raw(kobj, "Rect") != @syntax.PdfNull {
                widget_opt = Some(kobj)
              }
            }
          }
        }
      }
      let v_ref = raw(obj, "V")
      let v_obj = resolve(document, v_ref) catch { _ => @syntax.PdfNull }
      if v_obj is PdfDictionary(_) {
        let sig_num = match v_ref {
          PdfIndirect(n) => {
            seen_objects.insert(n)
            n
          }
          _ => -1
        }
        push_digital_sig(name, obj_num, sig_num, v_obj, page_opt, widget_opt)
      } else {
        check_entry_limit()
        let gen = if obj_num > 0 {
          self.generations.get(obj_num).unwrap_or(0)
        } else {
          0
        }
        let id = if obj_num > 0 {
          "sig-field-\{obj_num}:\{gen}"
        } else {
          "sig-field-inline-\{entries.length()}"
        }
        let rect = match (page_opt, widget_opt) {
          (Some(page), Some(w)) => sig_display_rect(document, page, w)
          _ => None
        }
        entries.push({
          id,
          index: entries.length(),
          kind: "empty-field",
          fieldName: name,
          pageId: page_opt.map(p => p.id),
          rect,
          filter: None,
          subFilter: None,
          name: None,
          signingReason: None,
          location: None,
          signingTime: None,
          byteRange: None,
          contentsLength: 0,
          coveredLength: 0,
          coversFullDocument: false,
          incrementalUpdatesAfter: false,
          uncoveredTailBytes: 0,
          permissionLevel: "unrestricted",
          hasDocMdp: false,
          docMdpP: None,
          hasFieldMdp: false,
          fieldMdpAction: None,
          hasPermsRef: false,
          structureStatus: "unknown",
          reason: "Unsigned signature field",
          objectNumber: obj_num,
        })
      }
      return
    }
    if kids is PdfArray(kid_list) {
      for kid in kid_list {
        walk_field(kid, ft, name, depth + 1)
      }
    }
  }
  let form = get(document, catalog, "AcroForm") catch { _ => @syntax.PdfNull }
  if form is PdfDictionary(_) {
    let fields = get(document, form, "Fields") catch { _ => @syntax.PdfNull }
    if fields is PdfArray(field_list) {
      for field_ref in field_list {
        walk_field(field_ref, @syntax.PdfNull, "", 0)
      }
    }
  }
  // Inspect page annotations not already covered by AcroForm /Fields.
  for entry in page_annots {
    let (page, id, obj) = entry
    if id > 0 && seen_objects.contains(id) {
      continue
    }
    guard obj is PdfDictionary(_) else { continue }
    let is_visual_mark = raw(obj, "ODSignature") == @syntax.PdfBoolean(true)
    let is_sig_ft = is_name(raw(obj, "FT"), "Sig")
    let is_sig_type = is_name(raw(obj, "Type"), "Sig") ||
      raw(obj, "ByteRange") != @syntax.PdfNull
    if is_sig_ft || is_sig_type {
      if id > 0 {
        seen_objects.insert(id)
      }
      let name = sig_opt_text(
        get(document, obj, "T") catch {
          _ => @syntax.PdfNull
        },
      ).unwrap_or("")
      if is_sig_type && !is_sig_ft {
        push_digital_sig(name, id, id, obj, Some(page), Some(obj))
      } else {
        let v_ref = raw(obj, "V")
        let v_obj = resolve(document, v_ref) catch { _ => @syntax.PdfNull }
        if v_obj is PdfDictionary(_) {
          let sig_num = match v_ref {
            PdfIndirect(n) => {
              seen_objects.insert(n)
              n
            }
            _ => -1
          }
          push_digital_sig(name, id, sig_num, v_obj, Some(page), Some(obj))
        } else {
          check_entry_limit()
          let gen = if id > 0 {
            self.generations.get(id).unwrap_or(0)
          } else {
            0
          }
          let sid = if id > 0 {
            "sig-field-\{id}:\{gen}"
          } else {
            "sig-field-annot-\{entries.length()}"
          }
          entries.push({
            id: sid,
            index: entries.length(),
            kind: "empty-field",
            fieldName: name,
            pageId: Some(page.id),
            rect: sig_display_rect(document, page, obj),
            filter: None,
            subFilter: None,
            name: None,
            signingReason: None,
            location: None,
            signingTime: None,
            byteRange: None,
            contentsLength: 0,
            coveredLength: 0,
            coversFullDocument: false,
            incrementalUpdatesAfter: false,
            uncoveredTailBytes: 0,
            permissionLevel: "unrestricted",
            hasDocMdp: false,
            docMdpP: None,
            hasFieldMdp: false,
            fieldMdpAction: None,
            hasPermsRef: false,
            structureStatus: "unknown",
            reason: "Unsigned signature field",
            objectNumber: id,
          })
        }
      }
    } else if is_visual_mark {
      if id > 0 {
        seen_objects.insert(id)
      }
      check_entry_limit()
      let gen = if id > 0 { self.generations.get(id).unwrap_or(0) } else { 0 }
      let mid = if id > 0 {
        "sig-mark-\{id}:\{gen}"
      } else {
        "sig-mark-annot-\{entries.length()}"
      }
      let author = sig_opt_text(
        get(document, obj, "T") catch {
          _ => @syntax.PdfNull
        },
      ).unwrap_or("")
      entries.push({
        id: mid,
        index: entries.length(),
        kind: "visual-mark",
        fieldName: author,
        pageId: Some(page.id),
        rect: sig_display_rect(document, page, obj),
        filter: None,
        subFilter: None,
        name: if author.is_empty() {
          None
        } else {
          Some(author)
        },
        signingReason: None,
        location: None,
        signingTime: None,
        byteRange: None,
        contentsLength: 0,
        coveredLength: 0,
        coversFullDocument: false,
        incrementalUpdatesAfter: false,
        uncoveredTailBytes: 0,
        permissionLevel: "unrestricted",
        hasDocMdp: false,
        docMdpP: None,
        hasFieldMdp: false,
        fieldMdpAction: None,
        hasPermsRef: false,
        structureStatus: "unknown",
        reason: "Visual signature stamp only; no cryptographic signature",
        objectNumber: id,
      })
    }
  }
  // Catch any orphaned /Type /Sig or /ByteRange objects not linked from AcroForm or /Annots.
  if self.ranged is None {
    let mut inspected = 0
    for (obj_id, _, obj) in document.parsed_object_entries() {
      inspected += 1
      if inspected > self.budget.objects {
        @failure.reject(
          "limit-exceeded", "Signature scan exceeded object budget",
        )
      }
      if seen_objects.contains(obj_id) {
        continue
      }
      if is_name(raw(obj, "Type"), "Sig") ||
        raw(obj, "ByteRange") != @syntax.PdfNull {
        seen_objects.insert(obj_id)
        push_digital_sig("", obj_id, obj_id, obj, None, None)
      }
    }
  }
  let has_sig = entries.any(e => e.kind == "digital-signature")
  (
    {
      revision: self.revision,
      fileSize: file_size,
      sourceDigest: source_digest,
      hasUnsavedEdits: self.stateId != 0,
      encrypted: self.permissions.encrypted,
      certified,
      hasSignature: has_sig,
      signatures: entries,
      warnings,
    },
    value_obj_map,
  )
}

///|
/// Read-only inspection of visual marks, empty signature fields, and digital signatures.
fn[T] PdfSession::with_signature_read(
  self : PdfSession,
  read : () -> T raise @failure.Failure,
) -> T raise @failure.Failure {
  if self.ranged is Some(_) {
    self.read_source("inspect-signatures", read)
  } else {
    pdf_bound(self.budget, () => read())
  }
}

///|
pub fn PdfSession::inspect_signatures(
  self : PdfSession,
  revision : Int32,
) -> PdfSignatureReport raise @failure.Failure {
  self.check(revision)
  self.with_signature_read(() => self.inspect_signatures_internal().0)
}

///|
/// Extract bounded raw /Contents DER bytes and ByteRange signed bytes (or SHA-256 digest)
/// for external host signature verification.
pub fn PdfSession::extract_signature_material(
  self : PdfSession,
  revision : Int32,
  signature_id~ : String? = None,
  index~ : Int32? = None,
  digest_only~ : Bool = false,
  max_bytes~ : Int32 = SigMaxMaterialBytes,
) -> PdfSignatureMaterial raise @failure.Failure {
  self.check(revision)
  guard signature_id is Some(_) || index is Some(_) else {
    @failure.reject("invalid-operation", "Specify signatureId or index")
  }
  guard max_bytes > 0 && max_bytes <= self.budget.fileBytes else {
    @failure.reject(
      "limit-exceeded", "Signature material maxBytes exceeds budget",
    )
  }
  self.with_signature_read(() => {
    let (report, _) = self.inspect_signatures_internal()
    let matched = report.signatures.filter(entry => {
      let id_ok = match signature_id {
        Some(id) => entry.id == id
        None => true
      }
      let idx_ok = match index {
        Some(i) => entry.index == i
        None => true
      }
      id_ok && idx_ok
    })
    guard matched.length() == 1 else {
      @failure.reject("invalid-operation", "Signature entry not found")
    }
    let entry = matched[0]
    guard entry.kind == "digital-signature" else {
      @failure.reject("invalid-operation", "Entry is not a digital signature")
    }
    guard entry.structureStatus == "valid" && entry.byteRange is Some(range) else {
      @failure.reject(
        "invalid-pdf",
        if entry.reason.is_empty() {
          "Signature structure is invalid"
        } else {
          entry.reason
        },
      )
    }
    let (file_size, read_slice, _, _) = self.sig_source_access()
    let a = range[0]
    let b = range[1]
    let c = range[2]
    let d = range[3]
    guard c.to_int64() + d.to_int64() <= file_size.to_int64() else {
      @failure.reject("invalid-pdf", "Signature /ByteRange extends past EOF")
    }
    let gap_view = read_slice(a + b, c - (a + b))
    guard gap_view.length() >= 4 &&
      gap_view[0] == b'<' &&
      gap_view[gap_view.length() - 1] == b'>' else {
      @failure.reject("invalid-pdf", "Invalid signature /Contents gap")
    }
    guard sig_decode_hex_strict(gap_view[1:gap_view.length() - 1])
      is Some(contents_bytes) else {
      @failure.reject("invalid-pdf", "Invalid hex in signature /Contents")
    }
    guard contents_bytes.length() <= max_bytes else {
      @failure.reject("limit-exceeded", "Signature /Contents exceeds maxBytes")
    }
    let covered = b.to_int64() + d.to_int64()
    guard covered <= self.budget.fileBytes.to_int64() else {
      @failure.reject(
        "limit-exceeded", "Signature ByteRange exceeds file budget",
      )
    }
    let part1 = read_slice(a, b)
    let part2 = read_slice(c, d)
    let signed_all : Array[Byte] = Array(capacity=covered.to_int())
    append_pdf_bytes(signed_all, part1)
    append_pdf_bytes(signed_all, part2)
    let full_signed = Bytes::from_array(signed_all)
    let digest_raw = sig_sha256_bytes(full_signed)
    let digest_hex = sig_bytes_to_hex_lower(digest_raw[:])
    let signed_data_bytes = if digest_only {
      digest_raw
    } else {
      guard full_signed.length() <= max_bytes else {
        @failure.reject(
          "limit-exceeded", "Signature signed data exceeds maxBytes",
        )
      }
      full_signed
    }
    {
      signatureId: entry.id,
      index: entry.index,
      filter: entry.filter,
      subFilter: entry.subFilter,
      name: entry.name,
      signingReason: entry.signingReason,
      location: entry.location,
      signingTime: entry.signingTime,
      byteRange: range,
      coveredLength: entry.coveredLength,
      coversFullDocument: entry.coversFullDocument,
      incrementalUpdatesAfter: entry.incrementalUpdatesAfter,
      permissionLevel: entry.permissionLevel,
      structureStatus: entry.structureStatus,
      reason: entry.reason,
      digestSha256: digest_hex,
      digestOnly: digest_only,
      contentsBytes: contents_bytes,
      signedDataBytes: signed_data_bytes,
    }
  })
}
