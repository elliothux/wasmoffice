///|
const MaxPptDepth : Int32 = 32

///|
priv struct PptSlideEntry {
  persist_id : Int32
  texts : Array[String]
}

///|
priv struct PptBlip {
  bytes : Bytes
}

///|
fn ppt_rec_header(
  data : BytesView,
  off : Int32,
) -> (Int32, Int32, Int32, Int32)? {
  if off + 8 > data.length() {
    return None
  }
  let ver_inst = le_u16(data, off)
  let rec_ver = ver_inst & 0x0F
  let rec_inst = (ver_inst >> 4) & 0x0FFF
  let rec_type = le_u16(data, off + 2)
  let rec_len = le_i32(data, off + 4)
  if rec_len < 0 || off + 8 + rec_len > data.length() {
    return None
  }
  Some((rec_ver, rec_inst, rec_type, rec_len))
}

///|
fn parse_pictures_stream(
  data : Bytes,
  budget : @common.ImportBudget,
) -> (Map[Int32, PptBlip], Array[PptBlip]) raise @failure.Failure {
  let by_offset : Map[Int32, PptBlip] = Map([])
  let seq : Array[PptBlip] = []
  let view = data[:]
  let mut pos = 0
  while ppt_rec_header(view, pos) is Some((_ver, inst, rtype, rlen)) {
    budget.charge_steps(1, part="ppt-pictures")
    let payload_start = pos + 8
    let payload_end = payload_start + rlen
    if rtype == 0xF01D || rtype == 0xF01E {
      // JPEG (0xF01D) or PNG (0xF01E) BLIP: skip 16B UID (+16B if second UID present) + 1B tag
      let has_two_uids = (rtype == 0xF01D && (inst == 0x46B || inst == 0x6E3)) ||
        (rtype == 0xF01E && (inst == 0x6E1 || inst == 0x6E3))
      let skip = if has_two_uids { 33 } else { 17 }
      if skip < rlen {
        let img = data[payload_start + skip:payload_end].to_owned()
        let blip : PptBlip = { bytes: img, }
        by_offset[pos] = blip
        seq.push(blip)
      }
    }
    pos = payload_end
  }
  (by_offset, seq)
}

///|
fn parse_persist_directory(
  data : Bytes,
  budget : @common.ImportBudget,
) -> Map[Int32, Int32] raise @failure.Failure {
  let map : Map[Int32, Int32] = Map([])
  let view = data[:]
  let mut last_user_edit = -1
  let mut pos = 0
  while ppt_rec_header(view, pos) is Some((_ver, _inst, rtype, rlen)) {
    budget.charge_steps(1, part="ppt-scan")
    if rtype == 0x0FF5 && rlen >= 20 {
      last_user_edit = pos
    }
    pos = pos + 8 + rlen
  }
  let visited_edits : Set[Int32] = Set([])
  let mut edit_off = last_user_edit
  while edit_off >= 0 && !visited_edits.contains(edit_off) {
    visited_edits.insert(edit_off)
    guard ppt_rec_header(view, edit_off) is Some((_v, _i, 0x0FF5, rlen)) &&
      rlen >= 20 else {
      break
    }
    let p = view[edit_off + 8:edit_off + 8 + rlen]
    let offset_last_edit = le_i32(p, 4)
    let offset_persist = le_i32(p, 8)
    if offset_persist >= 0 &&
      ppt_rec_header(view, offset_persist) is Some((_pv, _pi, 0x1772, prlen)) {
      let dp = view[offset_persist + 8:offset_persist + 8 + prlen]
      let mut dpos = 0
      while dpos + 4 <= dp.length() {
        budget.charge_steps(1, part="ppt-persist")
        let header = le_u32(dp, dpos)
        dpos += 4
        let persist_id_base = (header & 0x000FFFFFU).reinterpret_as_int()
        let count = ((header >> 20) & 0x00000FFFU).reinterpret_as_int()
        for i = 0; i < count && dpos + 4 <= dp.length(); i = i + 1 {
          let pid = persist_id_base + i
          let obj_off = le_i32(dp, dpos)
          dpos += 4
          if !map.contains(pid) {
            map[pid] = obj_off
          }
        }
      }
    }
    if offset_last_edit > 0 && offset_last_edit < view.length() {
      edit_off = offset_last_edit
    } else {
      break
    }
  }
  map
}

///|
fn collect_blip_offsets(
  data : BytesView,
  depth : Int32,
  out : Array[Int32],
  budget : @common.ImportBudget,
) -> Unit raise @failure.Failure {
  if depth > MaxPptDepth {
    return
  }
  let mut pos = 0
  while ppt_rec_header(data, pos) is Some((ver, _inst, rtype, rlen)) {
    budget.charge_steps(1, part="ppt-bstore")
    let payload = data[pos + 8:pos + 8 + rlen]
    if rtype == 0xF007 && payload.length() >= 36 {
      out.push(le_i32(payload, 28))
    } else if ver == 0x0F {
      collect_blip_offsets(payload, depth + 1, out, budget)
    }
    pos = pos + 8 + rlen
  }
}

///|
fn collect_doc_info(
  data : BytesView,
  depth : Int32,
  slide_w : Ref[Int64],
  slide_h : Ref[Int64],
  slides : Array[PptSlideEntry],
  blip_offsets : Array[Int32],
  budget : @common.ImportBudget,
) -> Unit raise @failure.Failure {
  if depth > MaxPptDepth {
    return
  }
  let mut pos = 0
  while ppt_rec_header(data, pos) is Some((ver, inst, rtype, rlen)) {
    budget.charge_steps(1, part="ppt-doc")
    let payload = data[pos + 8:pos + 8 + rlen]
    if rtype == 0x03E9 && payload.length() >= 8 {
      let cx = le_i32(payload, 0).to_int64()
      let cy = le_i32(payload, 4).to_int64()
      if cx > 0L && cy > 0L {
        slide_w.val = cx * 914400L / 576L
        slide_h.val = cy * 914400L / 576L
      }
    } else if rtype == 0x0FF0 && inst == 0 {
      let mut sp = 0
      let mut cur : PptSlideEntry? = None
      while ppt_rec_header(payload, sp) is Some((_sv, _si, stype, slen)) {
        budget.charge_steps(1, part="ppt-slwt")
        let spayload = payload[sp + 8:sp + 8 + slen]
        if stype == 0x03F3 && spayload.length() >= 4 {
          if cur is Some(entry) {
            slides.push(entry)
          }
          cur = Some({ persist_id: le_i32(spayload, 0), texts: [], })
        } else if stype == 0x0FA0 {
          if cur is Some(entry) {
            let txt = decode_utf16le(spayload, budget, "ppt-text")
            if !txt.is_empty() {
              entry.texts.push(txt)
            }
          }
        } else if stype == 0x0FA8 {
          if cur is Some(entry) {
            let txt = decode_cp1252(spayload)
            if !txt.is_empty() {
              entry.texts.push(txt)
            }
          }
        }
        sp = sp + 8 + slen
      }
      if cur is Some(entry) {
        slides.push(entry)
      }
    } else if rtype == 0xF001 {
      collect_blip_offsets(payload, depth + 1, blip_offsets, budget)
    } else if ver == 0x0F {
      collect_doc_info(
        payload,
        depth + 1,
        slide_w,
        slide_h,
        slides,
        blip_offsets,
        budget,
      )
    }
    pos = pos + 8 + rlen
  }
}

///|
fn parse_shape_texts(
  data : BytesView,
  out : Array[String],
  budget : @common.ImportBudget,
) -> Unit raise @failure.Failure {
  let mut pos = 0
  while ppt_rec_header(data, pos) is Some((_ver, _inst, rtype, rlen)) {
    budget.charge_steps(1, part="ppt-textbox")
    let payload = data[pos + 8:pos + 8 + rlen]
    if rtype == 0x0FA0 {
      let s = decode_utf16le(payload, budget, "ppt-text")
      if !s.is_empty() {
        out.push(s)
      }
    } else if rtype == 0x0FA8 {
      let s = decode_cp1252(payload)
      if !s.is_empty() {
        out.push(s)
      }
    }
    pos = pos + 8 + rlen
  }
}

///|
fn parse_opt_pib(data : BytesView, inst : Int32) -> Int32? {
  let mut pos = 0
  let count = inst
  for _ in 0..<count {
    if pos + 6 > data.length() {
      break
    }
    let prop_id = le_u16(data, pos)
    let pid = prop_id & 0x3FFF
    let val = le_i32(data, pos + 2)
    pos += 6
    if pid == 0x0104 && val > 0 {
      return Some(val)
    }
  }
  None
}

///|
fn parse_slide_shapes(
  data : BytesView,
  depth : Int32,
  slide : @common.PptxSlideBuilder,
  blip_offsets : Array[Int32],
  pic_by_offset : Map[Int32, PptBlip],
  pic_seq : Array[PptBlip],
  budget : @common.ImportBudget,
  collector : @common.ImportCollector,
  added_any : Ref[Bool],
) -> Unit raise @failure.Failure {
  if depth > MaxPptDepth {
    return
  }
  let mut pos = 0
  while ppt_rec_header(data, pos) is Some((ver, _inst, rtype, rlen)) {
    budget.charge_steps(1, part="ppt-shape")
    let payload = data[pos + 8:pos + 8 + rlen]
    if rtype == 0xF004 {
      let mut x = 457200L
      let mut y = 457200L
      let mut cx = 7315200L
      let mut cy = 1219200L
      let mut pib : Int32? = None
      let texts : Array[String] = []
      let mut sp = 0
      while ppt_rec_header(payload, sp) is Some((_sv, sinst, stype, slen)) {
        let spayload = payload[sp + 8:sp + 8 + slen]
        if stype == 0xF010 {
          if spayload.length() >= 8 {
            // MS-PPT SmallRectStruct: top, left, right, bottom (in master coords, 576/in)
            let top = le_i16(spayload, 0).to_int64()
            let left = le_i16(spayload, 2).to_int64()
            let right = le_i16(spayload, 4).to_int64()
            let bottom = le_i16(spayload, 6).to_int64()
            if right > left && bottom > top {
              x = left * 914400L / 576L
              y = top * 914400L / 576L
              cx = (right - left) * 914400L / 576L
              cy = (bottom - top) * 914400L / 576L
            }
          }
        } else if stype == 0xF00B {
          if parse_opt_pib(spayload, sinst) is Some(id) {
            pib = Some(id)
          }
        } else if stype == 0xF00D {
          parse_shape_texts(spayload, texts, budget)
        }
        sp = sp + 8 + slen
      }
      if pib is Some(idx) {
        let blip_opt = if idx >= 1 && idx <= blip_offsets.length() {
          pic_by_offset.get(blip_offsets[idx - 1])
        } else if idx >= 1 && idx <= pic_seq.length() {
          Some(pic_seq[idx - 1])
        } else {
          None
        }
        match blip_opt {
          Some(blip) => {
            budget.charge_objects(1, part="ppt-image")
            if slide.add_image(
                blip.bytes,
                budget,
                x,
                y,
                cx,
                cy,
                part="Pictures",
              ) {
              added_any.val = true
            } else {
              collector.loss(
                "image-skipped",
                "Pictures/pib=\{idx}",
                "ppt/media",
                "PPT embedded image was unsupported or exceeded pixel budget",
              )
            }
          }
          None =>
            collector.loss(
              "missing-resource",
              "Pictures/pib=\{idx}",
              "ppt/media",
              "Referenced PPT BLIP image was not found in Pictures stream",
            )
        }
      }
      if !texts.is_empty() {
        budget.charge_objects(1, part="ppt-shape")
        slide.add_text_shape(x, y, cx, cy, texts.join("\n"))
        added_any.val = true
      }
    } else if ver == 0x0F {
      parse_slide_shapes(
        payload,
        depth + 1,
        slide,
        blip_offsets,
        pic_by_offset,
        pic_seq,
        budget,
        collector,
        added_any,
      )
    }
    pos = pos + 8 + rlen
  }
}

///|
/// Converts a legacy PowerPoint 97-2003 OLE2 PPT binary into PPTX.
pub fn import_ppt(
  bytes : Bytes,
  budget~ : @common.ImportBudget = @common.ImportBudget::default(),
) -> @common.ImportResult raise @failure.Failure {
  let doc = open_ole2_unchecked(bytes, budget, "PPT")
  guard doc.find_ci("PowerPoint Document") is Some(ppt_entry) else {
    @failure.reject(
      "malformed-package", "Missing PPT PowerPoint Document stream",
    )
  }
  let stream = charge_ole2_read(doc, ppt_entry, budget)
  let collector = @common.ImportCollector::new()
  detect_ole2_macros(doc, collector, "PPT", "ppt/presentation.xml")
  let (pic_by_offset, pic_seq) = match doc.find_ci("Pictures") {
    Some(pe) => parse_pictures_stream(charge_ole2_read(doc, pe, budget), budget)
    None => (Map([]), [])
  }
  let slide_w : Ref[Int64] = { val: 9144000L, }
  let slide_h : Ref[Int64] = { val: 6858000L, }
  let slwt_slides : Array[PptSlideEntry] = []
  let blip_offsets : Array[Int32] = []
  collect_doc_info(
    stream[:],
    0,
    slide_w,
    slide_h,
    slwt_slides,
    blip_offsets,
    budget,
  )
  let persist_map = parse_persist_directory(stream, budget)
  let builder = @common.PptxBuilder::new()
  builder.set_slide_size_emu(slide_w.val, slide_h.val)
  if !slwt_slides.is_empty() {
    for i = 0; i < slwt_slides.length(); i = i + 1 {
      let entry = slwt_slides[i]
      let slide = builder.add_slide(name="Slide \{i + 1}")
      let added_any : Ref[Bool] = { val: false, }
      if persist_map.get(entry.persist_id) is Some(off) &&
        off >= 0 &&
        ppt_rec_header(stream[:], off) is Some((_v, _inst, 0x03EE, rlen)) {
        parse_slide_shapes(
          stream[off + 8:off + 8 + rlen],
          0,
          slide,
          blip_offsets,
          pic_by_offset,
          pic_seq,
          budget,
          collector,
          added_any,
        )
      }
      if !added_any.val {
        let mut y = 457200L
        for txt in entry.texts {
          budget.charge_objects(1, part="ppt-text")
          slide.add_text_shape(457200L, y, slide_w.val - 914400L, 914400L, txt)
          y += 1000000L
        }
      }
    }
  } else {
    // Fallback: scan top-level SlideContainer (0x03EE) records in stream order.
    let view = stream[:]
    let mut pos = 0
    let mut count = 0
    while ppt_rec_header(view, pos) is Some((_v, _inst, rtype, rlen)) {
      if rtype == 0x03EE {
        count += 1
        let slide = builder.add_slide(name="Slide \{count}")
        let added_any : Ref[Bool] = { val: false, }
        parse_slide_shapes(
          view[pos + 8:pos + 8 + rlen],
          0,
          slide,
          blip_offsets,
          pic_by_offset,
          pic_seq,
          budget,
          collector,
          added_any,
        )
      }
      pos = pos + 8 + rlen
    }
  }
  if builder.slides.is_empty() {
    ignore(builder.add_slide(name="Slide 1"))
    collector.warn(
      "empty-presentation", "PowerPoint Document", "No SlideListWithText or SlideContainer records found",
    )
  }
  collector.loss(
    "ppt-layout-simplified",
    "PowerPoint Document",
    "ppt/slides",
    "Legacy PPT animations, masters, and vector auto-shapes were simplified",
    severity="info",
  )
  let out = builder.build(budget)
  collector.finish("pptx", out)
}
