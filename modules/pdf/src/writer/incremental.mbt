///|
/// Byte-preserving incremental PDF writer supporting both classic `xref` tables
/// and PDF 1.5+ `/Type /XRef` streams.
///
/// Zero dependency on `wasmoffice/pdf/reader` or `flate`.

///|
priv struct WrittenObject {
  obj_num : Int32
  gen_num : Int32
  rel_offset : Int32
}

///|
fn append_bytes(out : Array[Byte], src : Bytes) -> Unit {
  for i in 0..<src.length() {
    out.push(src[i])
  }
}

///|
fn pad_left_zero(value : Int32, width : Int32) -> String {
  let s = value.to_string()
  let sb = StringBuilder()
  let mut pad = width - s.length()
  while pad > 0 {
    sb.write_char('0')
    pad -= 1
  }
  sb.write_string(s)
  sb.to_string()
}

///|
fn push_be_u32(out : Array[Byte], val : Int32) -> Unit {
  let u = val.reinterpret_as_uint()
  out.push(((u >> 24) & 0xFFU).to_byte())
  out.push(((u >> 16) & 0xFFU).to_byte())
  out.push(((u >> 8) & 0xFFU).to_byte())
  out.push((u & 0xFFU).to_byte())
}

///|
fn push_be_u16(out : Array[Byte], val : Int32) -> Unit {
  let u = val.reinterpret_as_uint()
  out.push(((u >> 8) & 0xFFU).to_byte())
  out.push((u & 0xFFU).to_byte())
}

///|
fn group_subsections(
  items : Array[WrittenObject],
) -> Array[(Int32, Int32, Int32)] {
  // Returns (start_obj, count, start_index_in_items).
  let runs : Array[(Int32, Int32, Int32)] = []
  let mut i = 0
  let n = items.length()
  while i < n {
    let start_obj = items[i].obj_num
    let mut count = 1
    while i + count < n && items[i + count].obj_num == start_obj + count {
      count += 1
    }
    runs.push((start_obj, count, i))
    i += count
  }
  runs
}

///|
fn append_common_trailer_entries(
  out : Array[Byte],
  new_size : Int32,
  trailer : @model.PdfTrailerMeta,
) -> Unit {
  append_ascii(
    out,
    "/Size \{new_size} /Root \{trailer.root_ref.to_pdf_string()} /Prev \{trailer.last_startxref}",
  )
  if trailer.info_ref is Some(info_ref) {
    append_ascii(out, " /Info \{info_ref.to_pdf_string()}")
  }
  if trailer.id_raw is Some(id_raw) {
    append_ascii(out, " /ID ")
    append_bytes(out, id_raw)
  }
}

///|
/// Build only the incremental suffix bytes to append to `source.original_bytes`.
/// Guarantees pre-flight validation of cancellation, source version, security, signatures,
/// and target `/Type /Page` dictionaries before emitting any byte.
pub fn write_incremental_suffix(
  source : @model.PdfIncrementalSource,
  state : @model.PdfState,
  expected_source_version? : @base.VersionId,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> (Bytes, @model.PdfSaveMetrics) raise @model.PdfError {
  @model.check_pdf_cancel(cancel)
  if expected_source_version is Some(exp) && exp != source.source_version {
    raise @model.VersionMismatch(
      expected=exp.value(),
      actual=source.source_version.value(),
    )
  }
  if source.source_version != state.source_version() {
    raise @model.VersionMismatch(
      expected=source.source_version.value(),
      actual=state.source_version().value(),
    )
  }
  if source.security.is_encrypted {
    raise @model.UnsupportedConstruct(reason="encrypted PDF cannot be modified")
  }
  if source.security.has_signatures {
    raise @model.PermissionDenied(detail="signed PDF forbids page modification")
  }
  if !source.security.can_modify_pages {
    raise @model.PermissionDenied(
      detail="PDF security permissions forbid page modification",
    )
  }
  let dirty = state.dirty_pages()
  let orig_len = source.original_bytes.length()
  if dirty.is_empty() {
    return (
      b"",
      {
        original_bytes_len: orig_len,
        appended_suffix_len: 0,
        output_bytes_len: orig_len,
        rewritten_objects: 0,
        prefix_preserved: false,
      },
    )
  }
  // Pre-validate and patch every dirty page dictionary before emitting any suffix bytes.
  let patched : Array[(@model.PdfObjRef, Bytes)] = Array(
    capacity=dirty.length(),
  )
  let mut max_updated_obj = 0
  for item in dirty {
    @model.check_pdf_cancel(cancel)
    let (meta, new_rot) = item
    let obj_ref = meta.obj_ref
    if obj_ref.obj_num <= 0 || obj_ref.gen_num < 0 {
      raise @model.InvalidObject(
        obj_num=obj_ref.obj_num,
        gen_num=obj_ref.gen_num,
        reason="invalid target page object reference",
      )
    }
    let raw_dict = match (source.resolve_raw_dict)(obj_ref) {
      @model.Found(bytes) => bytes
      @model.Missing =>
        raise @model.InvalidObject(
          obj_num=obj_ref.obj_num,
          gen_num=obj_ref.gen_num,
          reason="target page object not found in source PDF",
        )
      @model.Corrupt(reason) =>
        raise @model.InvalidObject(
          obj_num=obj_ref.obj_num,
          gen_num=obj_ref.gen_num,
          reason~,
        )
    }
    let updated_dict = patch_page_dict_rotate(raw_dict, obj_ref, new_rot)
    patched.push((obj_ref, updated_dict))
    if obj_ref.obj_num > max_updated_obj {
      max_updated_obj = obj_ref.obj_num
    }
  }
  @model.check_pdf_cancel(cancel)
  let out : Array[Byte] = []
  // Ensure clean separation from original EOF marker without touching original bytes.
  if orig_len > 0 &&
    source.original_bytes[orig_len - 1] != 0x0A &&
    source.original_bytes[orig_len - 1] != 0x0D {
    out.push(0x0A)
  }
  let pdf_offset = source.trailer.pdf_offset
  let written : Array[WrittenObject] = Array(capacity=patched.length() + 1)
  for pair in patched {
    let (obj_ref, dict_bytes) = pair
    let rel_offset = orig_len + out.length() - pdf_offset
    written.push({
      obj_num: obj_ref.obj_num,
      gen_num: obj_ref.gen_num,
      rel_offset,
    })
    append_ascii(out, "\{obj_ref.obj_num} \{obj_ref.gen_num} obj\n")
    append_bytes(out, dict_bytes)
    append_ascii(out, "\nendobj\n")
  }
  written.sort_by((a, b) => a.obj_num.compare(b.obj_num))
  let xref_rel_offset = orig_len + out.length() - pdf_offset
  let base_size = if max_updated_obj + 1 > source.trailer.size {
    max_updated_obj + 1
  } else {
    source.trailer.size
  }
  match source.trailer.xref_style {
    @model.ClassicTable => {
      let runs = group_subsections(written)
      append_ascii(out, "xref\n")
      for run in runs {
        let (start_obj, count, start_idx) = run
        append_ascii(out, "\{start_obj} \{count}\n")
        for k in 0..<count {
          let entry = written[start_idx + k]
          append_ascii(
            out,
            "\{pad_left_zero(entry.rel_offset, 10)} \{pad_left_zero(entry.gen_num, 5)} n\r\n",
          )
        }
      }
      append_ascii(out, "trailer\n<< ")
      append_common_trailer_entries(out, base_size, source.trailer)
      append_ascii(out, " >>\nstartxref\n\{xref_rel_offset}\n%%EOF\n")
    }
    @model.XRefStream => {
      let xref_obj_num = base_size
      let new_size = xref_obj_num + 1
      written.push({
        obj_num: xref_obj_num,
        gen_num: 0,
        rel_offset: xref_rel_offset,
      })
      written.sort_by((a, b) => a.obj_num.compare(b.obj_num))
      let runs = group_subsections(written)
      let stm_data : Array[Byte] = Array(capacity=written.length() * 7)
      for entry in written {
        stm_data.push(1)
        push_be_u32(stm_data, entry.rel_offset)
        push_be_u16(stm_data, entry.gen_num)
      }
      append_ascii(out, "\{xref_obj_num} 0 obj\n<< /Type /XRef ")
      append_common_trailer_entries(out, new_size, source.trailer)
      append_ascii(out, " /W [1 4 2] /Index [")
      for r_idx in 0..<runs.length() {
        let (start_obj, count, _) = runs[r_idx]
        if r_idx > 0 {
          out.push(b' ')
        }
        append_ascii(out, "\{start_obj} \{count}")
      }
      append_ascii(out, "] /Length \{stm_data.length()} >>\nstream\n")
      for b in stm_data {
        out.push(b)
      }
      append_ascii(
        out,
        "\nendstream\nendobj\nstartxref\n\{xref_rel_offset}\n%%EOF\n",
      )
    }
  }
  let suffix = Bytes::from_array(out[:])
  let metrics : @model.PdfSaveMetrics = {
    original_bytes_len: orig_len,
    appended_suffix_len: suffix.length(),
    output_bytes_len: orig_len + suffix.length(),
    rewritten_objects: patched.length(),
    prefix_preserved: false,
  }
  (suffix, metrics)
}

///|
/// Build a complete PDF by appending the incremental suffix to `source.original_bytes`,
/// guaranteeing byte-for-byte prefix preservation (`output[0..orig_len] == source.original_bytes`).
pub fn write_incremental_pdf(
  source : @model.PdfIncrementalSource,
  state : @model.PdfState,
  expected_source_version? : @base.VersionId,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> (Bytes, @model.PdfSaveMetrics) raise @model.PdfError {
  let (suffix, metrics) = write_incremental_suffix(
    source,
    state,
    expected_source_version?,
    cancel~,
  )
  if suffix.is_empty() {
    return (source.original_bytes, { ..metrics, prefix_preserved: true, })
  }
  let orig = source.original_bytes
  let out : Array[Byte] = Array(capacity=orig.length() + suffix.length())
  append_bytes(out, orig)
  append_bytes(out, suffix)
  let result = Bytes::from_array(out[:])
  let mut prefix_ok = result.length() >= orig.length()
  if prefix_ok {
    for i in 0..<orig.length() {
      if result[i] != orig[i] {
        prefix_ok = false
        break
      }
    }
  }
  (result, { ..metrics, prefix_preserved: prefix_ok, })
}

///|
fn emit_incremental_objects_suffix(
  source : @model.PdfIncrementalSource,
  patched : Array[(@model.PdfObjRef, Bytes)],
  next_obj_num : Int32,
) -> (Bytes, @model.PdfSaveMetrics) {
  let orig_len = source.original_bytes.length()
  let out : Array[Byte] = []
  if orig_len > 0 &&
    source.original_bytes[orig_len - 1] != 0x0A &&
    source.original_bytes[orig_len - 1] != 0x0D {
    out.push(0x0A)
  }
  let pdf_offset = source.trailer.pdf_offset
  let written : Array[WrittenObject] = Array(capacity=patched.length() + 1)
  for pair in patched {
    let (obj_ref, obj_bytes) = pair
    let rel_offset = orig_len + out.length() - pdf_offset
    written.push({
      obj_num: obj_ref.obj_num,
      gen_num: obj_ref.gen_num,
      rel_offset,
    })
    append_ascii(out, "\{obj_ref.obj_num} \{obj_ref.gen_num} obj\n")
    append_bytes(out, obj_bytes)
    append_ascii(out, "\nendobj\n")
  }
  written.sort_by((a, b) => a.obj_num.compare(b.obj_num))
  let xref_rel_offset = orig_len + out.length() - pdf_offset
  let base_size = if next_obj_num > source.trailer.size {
    next_obj_num
  } else {
    source.trailer.size
  }
  match source.trailer.xref_style {
    @model.ClassicTable => {
      let runs = group_subsections(written)
      append_ascii(out, "xref\n")
      for run in runs {
        let (start_obj, count, start_idx) = run
        append_ascii(out, "\{start_obj} \{count}\n")
        for k in 0..<count {
          let entry = written[start_idx + k]
          append_ascii(
            out,
            "\{pad_left_zero(entry.rel_offset, 10)} \{pad_left_zero(entry.gen_num, 5)} n\r\n",
          )
        }
      }
      append_ascii(out, "trailer\n<< ")
      append_common_trailer_entries(out, base_size, source.trailer)
      append_ascii(out, " >>\nstartxref\n\{xref_rel_offset}\n%%EOF\n")
    }
    @model.XRefStream => {
      let xref_obj_num = base_size
      let new_size = xref_obj_num + 1
      written.push({
        obj_num: xref_obj_num,
        gen_num: 0,
        rel_offset: xref_rel_offset,
      })
      written.sort_by((a, b) => a.obj_num.compare(b.obj_num))
      let runs = group_subsections(written)
      let stm_data : Array[Byte] = Array(capacity=written.length() * 7)
      for entry in written {
        stm_data.push(1)
        push_be_u32(stm_data, entry.rel_offset)
        push_be_u16(stm_data, entry.gen_num)
      }
      append_ascii(out, "\{xref_obj_num} 0 obj\n<< /Type /XRef ")
      append_common_trailer_entries(out, new_size, source.trailer)
      append_ascii(out, " /W [1 4 2] /Index [")
      for r_idx in 0..<runs.length() {
        let (start_obj, count, _) = runs[r_idx]
        if r_idx > 0 {
          out.push(b' ')
        }
        append_ascii(out, "\{start_obj} \{count}")
      }
      append_ascii(out, "] /Length \{stm_data.length()} >>\nstream\n")
      for b in stm_data {
        out.push(b)
      }
      append_ascii(
        out,
        "\nendstream\nendobj\nstartxref\n\{xref_rel_offset}\n%%EOF\n",
      )
    }
  }
  let suffix = Bytes::from_array(out[:])
  let metrics : @model.PdfSaveMetrics = {
    original_bytes_len: orig_len,
    appended_suffix_len: suffix.length(),
    output_bytes_len: orig_len + suffix.length(),
    rewritten_objects: patched.length(),
    prefix_preserved: false,
  }
  (suffix, metrics)
}

///|
/// Build an incremental suffix covering rotations, page tree reorganization,
/// annotations with `/AP /N` streams, and interactive AcroForm fills with `/AP /N` streams.
pub fn write_incremental_edits_suffix(
  source : @model.PdfIncrementalSourceExt,
  state : @model.PdfState,
  expected_source_version? : @base.VersionId,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> (Bytes, @model.PdfSaveMetrics) raise @model.PdfError {
  @model.check_pdf_cancel(cancel)
  let base = source.base
  if expected_source_version is Some(exp) && exp != base.source_version {
    raise @model.VersionMismatch(
      expected=exp.value(),
      actual=base.source_version.value(),
    )
  }
  if base.source_version != state.source_version() {
    raise @model.VersionMismatch(
      expected=base.source_version.value(),
      actual=state.source_version().value(),
    )
  }
  if base.security.is_encrypted {
    raise @model.UnsupportedConstruct(reason="encrypted PDF cannot be modified")
  }
  if base.security.has_signatures {
    raise @model.PermissionDenied(detail="signed PDF forbids page modification")
  }
  if !base.security.can_modify_pages {
    raise @model.PermissionDenied(
      detail="PDF security permissions forbid page modification",
    )
  }
  let orig_len = base.original_bytes.length()
  if !state.has_dirty_edits() {
    return (
      b"",
      {
        original_bytes_len: orig_len,
        appended_suffix_len: 0,
        output_bytes_len: orig_len,
        rewritten_objects: 0,
        prefix_preserved: false,
      },
    )
  }
  // Keep single-purpose rotation-only saves on the minimal 1-object path.
  if !state.has_page_order_change() &&
    state.dirty_annotation_entries().is_empty() &&
    state.form_override_entries().is_empty() {
    return write_incremental_suffix(
      base,
      state,
      expected_source_version?,
      cancel~,
    )
  }
  let (emitted, next_obj) = collect_incremental_edit_objects(
    source,
    state,
    base.trailer.size,
    cancel,
  )
  @model.check_pdf_cancel(cancel)
  if emitted.is_empty() {
    return (
      b"",
      {
        original_bytes_len: orig_len,
        appended_suffix_len: 0,
        output_bytes_len: orig_len,
        rewritten_objects: 0,
        prefix_preserved: false,
      },
    )
  }
  emit_incremental_objects_suffix(base, emitted, next_obj)
}

///|
/// Build a complete PDF appending the incremental edit suffix with byte-for-byte prefix preservation.
pub fn write_incremental_edits_pdf(
  source : @model.PdfIncrementalSourceExt,
  state : @model.PdfState,
  expected_source_version? : @base.VersionId,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> (Bytes, @model.PdfSaveMetrics) raise @model.PdfError {
  let (suffix, metrics) = write_incremental_edits_suffix(
    source,
    state,
    expected_source_version?,
    cancel~,
  )
  if suffix.is_empty() {
    return (source.base.original_bytes, { ..metrics, prefix_preserved: true, })
  }
  let orig = source.base.original_bytes
  let out : Array[Byte] = Array(capacity=orig.length() + suffix.length())
  append_bytes(out, orig)
  append_bytes(out, suffix)
  let result = Bytes::from_array(out[:])
  let mut prefix_ok = result.length() >= orig.length()
  if prefix_ok {
    for i in 0..<orig.length() {
      if result[i] != orig[i] {
        prefix_ok = false
        break
      }
    }
  }
  (result, { ..metrics, prefix_preserved: prefix_ok, })
}
