///|
/// Task/document/font-environment identity fingerprinting and zero-copy
/// `DocLayoutSnapshot` -> `DocxLayoutDoc` incremental bridge.

///|
fn doc_block_at(doc : DocxLayoutDoc, index : Int32) -> LayoutBlock {
  doc.blocks.get_by_rank(index).unwrap().payload
}

///|
fn splitmix64(x : UInt64) -> UInt64 {
  let mut z = x + 0x9E3779B97F4A7C15UL
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL
  z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL
  z ^ (z >> 31)
}

///|
fn fnv_bool(hash : UInt64, value : Bool) -> UInt64 {
  fnv_u64(hash, if value { 1UL } else { 0UL })
}

///|
fn fnv_opt_face_metrics(
  hash : UInt64,
  face : @fonts.FontFaceMetrics?,
) -> UInt64 {
  match face {
    None => fnv_u64(hash, 0UL)
    Some(f) => {
      let mut h = fnv_u64(hash, 1UL)
      h = fnv_u64(h, f.face_id)
      h = fnv_u64(h, f.version)
      h = fnv_string(h, f.family)
      h = fnv_i32(h, f.weight)
      h = fnv_bool(h, f.italic)
      h = fnv_i32(h, f.units_per_em)
      h = fnv_i32(h, f.ascent)
      h = fnv_i32(h, f.descent)
      h = fnv_i32(h, f.line_gap)
      h = fnv_u64(h, f.glyph_id_salt.to_uint64())
      h = fnv_bool(h, f.covers_unmapped)
      h = fnv_i32(h, f.glyph_count())
      match f.default_advance_units {
        Some(adv) => fnv_i32(fnv_u64(h, 1UL), adv)
        None => fnv_u64(h, 0UL)
      }
    }
  }
}

///|
fn block_fingerprint(idx : Int32, block : LayoutBlock) -> UInt64 {
  let mut h = 0xCBF29CE484222325UL
  h = fnv_i32(h, idx)
  h = fnv_u64(h, block.id().value())
  h = fnv_u64(h, block.revision())
  match block {
    Paragraph(
      id=_,
      text~,
      style~,
      space_before~,
      space_after~,
      first_line_indent~,
      keep_next~,
      keep_lines~,
      footnotes~,
      floats~,
      revision=_,
    ) => {
      h = fnv_u64(h, 1UL)
      h = fnv_string(h, text)
      h = fnv_style(h, style)
      h = fnv_f64(h, space_before)
      h = fnv_f64(h, space_after)
      h = fnv_f64(h, first_line_indent)
      h = fnv_bool(h, keep_next)
      h = fnv_bool(h, keep_lines)
      h = fnv_i32(h, footnotes.length())
      for fn_def in footnotes {
        h = fnv_u64(h, fn_def.id)
        h = fnv_u64(h, fn_def.revision)
        h = fnv_string(h, fn_def.text)
        h = fnv_style(h, fn_def.style)
      }
      h = fnv_i32(h, floats.length())
      for fl_def in floats {
        h = fnv_u64(h, fl_def.id)
        h = fnv_u64(h, fl_def.revision)
        h = fnv_f64(h, fl_def.width)
        h = fnv_f64(h, fl_def.height)
        h = fnv_bool(h, fl_def.align_right)
      }
    }
    Table(id=_, header_rows~, body_rows~, col_widths~, row_padding~, revision=_) => {
      h = fnv_u64(h, 2UL)
      h = fnv_f64(h, row_padding)
      h = fnv_i32(h, col_widths.length())
      for cw in col_widths {
        h = fnv_f64(h, cw)
      }
      h = fnv_i32(h, header_rows.length())
      for row in header_rows {
        h = fnv_u64(h, row.id)
        h = fnv_u64(h, row.revision)
        h = fnv_i32(h, row.cells.length())
        for cell in row.cells {
          h = fnv_string(h, cell.text)
          h = fnv_style(h, cell.style)
          h = fnv_u64(h, cell.revision)
          h = fnv_i32(h, cell.grid_span)
          h = fnv_u64(
            h,
            match cell.v_merge {
              MergeNone => 0UL
              MergeRestart => 1UL
              MergeContinue => 2UL
            },
          )
        }
      }
      h = fnv_i32(h, body_rows.length())
      for row in body_rows {
        h = fnv_u64(h, row.id)
        h = fnv_u64(h, row.revision)
        h = fnv_i32(h, row.cells.length())
        for cell in row.cells {
          h = fnv_string(h, cell.text)
          h = fnv_style(h, cell.style)
          h = fnv_u64(h, cell.revision)
          h = fnv_i32(h, cell.grid_span)
          h = fnv_u64(
            h,
            match cell.v_merge {
              MergeNone => 0UL
              MergeRestart => 1UL
              MergeContinue => 2UL
            },
          )
        }
      }
    }
    SectionBreak(id=_, spec~, revision=_) => {
      h = fnv_u64(h, 3UL)
      h = fnv_u64(h, spec.geometry_digest(false))
      h = fnv_u64(h, spec.geometry_digest(true))
    }
  }
  splitmix64(h)
}

///|
fn block_slot_hash(
  idx : Int32,
  entry_id : @base.NodeId,
  entry_rev : @base.NodeRev,
  block : LayoutBlock,
) -> UInt64 {
  let mut h = 0xCBF29CE484222325UL
  h = fnv_i32(h, idx)
  h = fnv_u64(h, entry_id.value())
  h = fnv_u64(h, entry_rev.value())
  h = fnv_u64(h, block_fingerprint(idx, block))
  splitmix64(h)
}

///|
fn xor_fold_entries(entries : Array[@sequence.SeqEntry[LayoutBlock]]) -> UInt64 {
  let mut digest = 0UL
  for i in 0..<entries.length() {
    let entry = entries[i]
    digest = digest ^ block_slot_hash(i, entry.id, entry.rev, entry.payload)
  }
  digest
}

///|
/// Deterministic O(1) 64-bit fingerprint covering `doc_revision`, block count,
/// initial section geometry, and the incrementally maintained `blocks_xor_digest`.
fn compute_doc_identity(doc : DocxLayoutDoc) -> UInt64 {
  let mut h = 0xCBF29CE484222325UL
  h = fnv_u64(h, doc.doc_revision)
  h = fnv_i32(h, doc.blocks.length())
  h = fnv_u64(h, doc.initial_section.geometry_digest(false))
  h = fnv_u64(h, doc.initial_section.geometry_digest(true))
  h = fnv_u64(h, doc.blocks_xor_digest)
  splitmix64(h)
}

///|
/// Deterministic 64-bit fingerprint of `LayoutFontEnv` public fields, probed
/// primary/fallback/style faces, and every face referenced by built pages.
fn compute_env_identity(
  env : @fonts.LayoutFontEnv,
  style_keys : Array[(String, Int32, Bool)],
  used_faces : Array[@fonts.FontFaceRef],
) -> UInt64 {
  let mut h = 0xCBF29CE484222325UL
  h = fnv_string(h, env.primary_family)
  h = fnv_i32(h, env.fallback_families.length())
  for fam in env.fallback_families {
    h = fnv_string(h, fam)
  }
  h = fnv_string(h, env.language)
  h = fnv_string(h, env.compat_mode)
  h = fnv_u64(h, env.shaping_flags.to_uint64())
  // Probe primary and fallback families across common weight/italic slots.
  let probe_families : Array[String] = []
  let seen_fam : Map[String, Bool] = Map([])
  let add_fam = (fam : String) => {
    if !seen_fam.contains(fam) {
      seen_fam[fam] = true
      probe_families.push(fam)
    }
  }
  add_fam(env.primary_family)
  for fam in env.fallback_families {
    add_fam(fam)
  }
  probe_families.sort()
  for fam in probe_families {
    h = fnv_string(h, fam)
    let pref : String? = if fam.is_empty() { None } else { Some(fam) }
    for weight in [400, 700] {
      for italic in [false, true] {
        h = fnv_opt_face_metrics(
          h,
          env.primary_face_metrics(preferred_family?=pref, weight~, italic~),
        )
      }
    }
  }
  // Probe exact style tuples seen in already-built pages.
  let sorted_keys : Array[(String, Int32, Bool)] = []
  for k in style_keys {
    sorted_keys.push(k)
  }
  sorted_keys.sort_by((a, b) => {
    let (af, aw, ai) = a
    let (bf, bw, bi) = b
    if af < bf {
      -1
    } else if af > bf {
      1
    } else if aw < bw {
      -1
    } else if aw > bw {
      1
    } else if ai == bi {
      0
    } else if !ai {
      -1
    } else {
      1
    }
  })
  for k in sorted_keys {
    let (fam, weight, italic) = k
    h = fnv_string(h, fam)
    h = fnv_i32(h, weight)
    h = fnv_bool(h, italic)
    let pref : String? = if fam.is_empty() { None } else { Some(fam) }
    h = fnv_opt_face_metrics(
      h,
      env.primary_face_metrics(preferred_family?=pref, weight~, italic~),
    )
  }
  // Hash every face ID used by already-built pages.
  let used_ids : Array[UInt64] = []
  for fref in used_faces {
    if fref.face_id != 0UL {
      used_ids.push(fref.face_id)
    }
  }
  used_ids.sort()
  h = fnv_i32(h, used_ids.length())
  for fid in used_ids {
    h = fnv_u64(h, fid)
    h = fnv_opt_face_metrics(h, env.get_face(fid))
  }
  splitmix64(h)
}

///|
fn parse_footnote_numeric_id(raw : String) -> UInt64 {
  let trimmed = raw.trim().to_owned()
  let mut acc = 0UL
  let mut ok = !trimmed.is_empty()
  for i in 0..<trimmed.length() {
    let cu = trimmed[i].to_int()
    if cu < '0'.to_int() || cu > '9'.to_int() {
      ok = false
      break
    }
    acc = acc * 10UL + (cu - '0'.to_int()).to_uint64()
  }
  if ok && acc > 0UL {
    acc
  } else {
    fnv_string(0xCBF29CE484222325UL, raw)
  }
}

///|
fn section_meta_to_spec(
  meta : @model.DocSectionMeta,
  default_style : @text.TextStyle,
) -> SectionLayoutSpec {
  {
    page_width: meta.page_width_pt,
    page_height: meta.page_height_pt,
    margin_top: meta.margin_top_pt,
    margin_bottom: meta.margin_bottom_pt,
    margin_left_odd: meta.margin_left_pt,
    margin_right_odd: meta.margin_right_pt,
    margin_left_even: meta.margin_left_pt,
    margin_right_even: meta.margin_right_pt,
    columns: meta.columns,
    column_gap: meta.column_gap_pt,
    header_template: meta.header_template,
    footer_template: meta.footer_template,
    header_style: default_style,
    footer_style: default_style,
  }
}

///|
/// Builds a `DocxLayoutDoc` from a `@model.DocumentState` and semantic
/// `@model.DocLayoutSnapshot` using $O(\log N)$ `paragraph_by_id` lookups
/// without ever calling `state.to_array()`.
pub fn DocxLayoutDoc::from_layout_snapshot(
  state : @model.DocumentState,
  snap : @model.DocLayoutSnapshot,
  default_style~ : @text.TextStyle,
) -> DocxLayoutDoc raise @base.CoreError {
  let entries : Array[@sequence.SeqEntry[LayoutBlock]] = []
  let fn_style : @text.TextStyle = {
    ..default_style,
    font_size_pt: if default_style.font_size_pt > 2.0 {
      default_style.font_size_pt - 2.0
    } else {
      default_style.font_size_pt
    },
  }
  let mut next_row_id = 1UL
  for body_block in snap.body_blocks {
    match body_block {
      @model.ParagraphRef(pid) => {
        guard state.paragraph_by_id(pid) is Some(p) else { continue }
        let meta = match snap.paragraph_meta.get(pid) {
          Some(m) => m
          None => @model.ParagraphLayoutMeta::default()
        }
        let style : @text.TextStyle = {
          ..default_style,
          font_family: match meta.font_family {
            Some(f) if !f.is_empty() => f
            _ => default_style.font_family
          },
          font_size_pt: match meta.font_size_pt {
            Some(s) if s > 0.0 => s
            _ => default_style.font_size_pt
          },
        }
        let footnotes : Array[FootnoteDef] = []
        for fid in meta.footnote_ids {
          if snap.footnotes.get(fid) is Some(fn_meta) {
            footnotes.push({
              id: parse_footnote_numeric_id(fn_meta.id),
              text: fn_meta.text,
              style: fn_style,
              revision: 1UL,
            })
          }
        }
        let floats : Array[FloatDef] = []
        for fl in meta.floats {
          floats.push({
            id: fl.id,
            width: fl.width_pt,
            height: fl.height_pt,
            align_right: fl.align_right,
            revision: 1UL,
          })
        }
        let rev = p.content_rev.value()
        let block = Paragraph(
          id=pid,
          text=p.text,
          style~,
          space_before=meta.space_before_pt,
          space_after=meta.space_after_pt,
          first_line_indent=meta.first_line_indent_pt,
          keep_next=meta.keep_next,
          keep_lines=meta.keep_lines,
          footnotes=ReadOnlyArray::from_array(footnotes),
          floats=ReadOnlyArray::from_array(floats),
          revision=rev,
        )
        entries.push(
          @sequence.SeqEntry::new(
            pid,
            @base.NodeRev::new(rev + 1UL),
            p.text.length(),
            block,
          ),
        )
      }
      @model.TableBlock(tbl) => {
        let header_rows : Array[TableRowDef] = []
        let body_rows : Array[TableRowDef] = []
        let tbl_rev = if tbl.revision > 0UL { tbl.revision } else { 1UL }
        for row in tbl.rows {
          let cells : Array[TableCellDef] = []
          for cell in row.cells {
            let vm = match cell.v_merge {
              @model.MergeNone => MergeNone
              @model.MergeRestart => MergeRestart
              @model.MergeContinue => MergeContinue
            }
            cells.push({
              text: cell.text,
              style: default_style,
              revision: tbl_rev,
              grid_span: if cell.grid_span >= 1 {
                cell.grid_span
              } else {
                1
              },
              v_merge: vm,
            })
          }
          let row_def : TableRowDef = {
            id: next_row_id,
            cells: ReadOnlyArray::from_array(cells),
            revision: tbl_rev,
          }
          next_row_id += 1UL
          if row.is_header {
            header_rows.push(row_def)
          } else {
            body_rows.push(row_def)
          }
        }
        let block = Table(
          id=tbl.id,
          header_rows=ReadOnlyArray::from_array(header_rows),
          body_rows=ReadOnlyArray::from_array(body_rows),
          col_widths=tbl.col_widths_pt,
          row_padding=4.0,
          revision=tbl_rev,
        )
        entries.push(
          @sequence.SeqEntry::new(
            tbl.id,
            @base.NodeRev::new(tbl_rev + 1UL),
            1,
            block,
          ),
        )
      }
      @model.SectionBreakBlock(break_id, sec_meta) => {
        let block = SectionBreak(
          id=break_id,
          spec=section_meta_to_spec(sec_meta, default_style),
          revision=1UL,
        )
        entries.push(
          @sequence.SeqEntry::new(break_id, @base.NodeRev::new(2UL), 1, block),
        )
      }
    }
  }
  {
    blocks: @sequence.PersistentSeq::from_array(entries),
    initial_section: section_meta_to_spec(snap.initial_section, default_style),
    doc_revision: state.content_rev().value(),
    blocks_xor_digest: xor_fold_entries(entries),
  }
}

///|
/// Replaces block `idx` with `next_block` and updates `blocks_xor_digest` in O(1)
/// hash time without scanning the document.
pub fn DocxLayoutDoc::with_updated_block(
  self : DocxLayoutDoc,
  idx : Int32,
  next_block : LayoutBlock,
  next_rev : UInt64,
) -> DocxLayoutDoc raise @base.CoreError {
  guard self.blocks.get_by_rank(idx) is Some(old_entry) else {
    raise @base.OutOfBounds(index=idx, len=self.blocks.length())
  }
  let next_entry = @sequence.SeqEntry::new(
    next_block.id(),
    old_entry.rev.next(),
    old_entry.weight,
    next_block,
  )
  let blocks = self.blocks.update_at(idx, next_entry)
  let blocks_xor_digest = self.blocks_xor_digest ^
    block_slot_hash(idx, old_entry.id, old_entry.rev, old_entry.payload) ^
    block_slot_hash(idx, next_entry.id, next_entry.rev, next_entry.payload)
  {
    blocks,
    initial_section: self.initial_section,
    doc_revision: next_rev,
    blocks_xor_digest,
  }
}

///|
/// Applies only `dirty_ids` to `self.blocks` using $O(\Delta \log N)$
/// `state.paragraph_by_id` lookups and persistent tree updates, never calling
/// `state.to_array()`.
pub fn DocxLayoutDoc::apply_dirty_paragraphs(
  self : DocxLayoutDoc,
  state : @model.DocumentState,
  dirty_ids : ReadOnlyArray[@base.NodeId],
  block_index : Map[@base.NodeId, Int32],
  next_rev : UInt64,
) -> DocxLayoutDoc raise @base.CoreError {
  let mut blocks = self.blocks
  let mut blocks_xor_digest = self.blocks_xor_digest
  for pid in dirty_ids {
    guard state.paragraph_by_id(pid) is Some(p) else { continue }
    let idx_opt = match block_index.get(pid) {
      Some(i) => Some(i)
      None => blocks.locate_by_id(pid)
    }
    guard idx_opt is Some(idx) else { continue }
    guard blocks.get_by_rank(idx) is Some(entry) else { continue }
    match entry.payload {
      Paragraph(
        id~,
        style~,
        space_before~,
        space_after~,
        first_line_indent~,
        keep_next~,
        keep_lines~,
        footnotes~,
        floats~,
        ..
      ) => {
        let updated_block = Paragraph(
          id~,
          text=p.text,
          style~,
          space_before~,
          space_after~,
          first_line_indent~,
          keep_next~,
          keep_lines~,
          footnotes~,
          floats~,
          revision=p.content_rev.value(),
        )
        let updated_entry = @sequence.SeqEntry::new(
          id,
          entry.rev.next(),
          p.text.length(),
          updated_block,
        )
        blocks = blocks.update_at(idx, updated_entry)
        blocks_xor_digest = blocks_xor_digest ^
          block_slot_hash(idx, entry.id, entry.rev, entry.payload) ^
          block_slot_hash(
            idx,
            updated_entry.id,
            updated_entry.rev,
            updated_entry.payload,
          )
      }
      _ => ()
    }
  }
  {
    blocks,
    initial_section: self.initial_section,
    doc_revision: next_rev,
    blocks_xor_digest,
  }
}
