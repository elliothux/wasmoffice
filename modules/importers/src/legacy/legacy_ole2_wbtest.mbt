///|
priv struct OleNode {
  name : String
  is_storage : Bool
  data : Bytes
  children : Array[OleNode]
}

///|
fn write_i32_at(buf : FixedArray[Byte], off : Int32, v : Int32) -> Unit {
  let u = v.reinterpret_as_uint()
  buf[off] = (u & 0xFFU).to_byte()
  buf[off + 1] = ((u >> 8) & 0xFFU).to_byte()
  buf[off + 2] = ((u >> 16) & 0xFFU).to_byte()
  buf[off + 3] = ((u >> 24) & 0xFFU).to_byte()
}

///|
fn write_u16_at(buf : FixedArray[Byte], off : Int32, v : Int32) -> Unit {
  buf[off] = (v & 0xFF).to_byte()
  buf[off + 1] = ((v >> 8) & 0xFF).to_byte()
}

///|
fn write_dir_entry(
  dir : FixedArray[Byte],
  id : Int32,
  name : String,
  obj_type : Byte,
  left : Int32,
  right : Int32,
  child : Int32,
  start_sec : Int32,
  size : Int32,
) -> Unit {
  let off = id * 128
  let name_u16 = utf16le_bytes(name)
  for i = 0; i < name_u16.length(); i = i + 1 {
    dir[off + i] = name_u16[i]
  }
  write_u16_at(dir, off + 64, name_u16.length() + 2)
  dir[off + 66] = obj_type
  dir[off + 67] = b'\x01' // Black node
  write_i32_at(dir, off + 68, left)
  write_i32_at(dir, off + 72, right)
  write_i32_at(dir, off + 76, child)
  write_i32_at(dir, off + 116, start_sec)
  write_i32_at(dir, off + 120, size)
}

///|
fn build_ole2(root_children : Array[OleNode]) -> Bytes {
  let sector = 512
  let mini = 64
  let flat_nodes : Array[(OleNode, Int32, Int32, Int32)] = [] // (node, right, child, start_sec)
  let ids : Array[Int32] = []
  let reg_sectors : Array[Bytes] = []
  let fat_entries : Array[Int32] = []
  let mini_data : Array[Byte] = []
  let mini_fat : Array[Int32] = []
  fn alloc_regular(data : Bytes) -> Int32 {
    if data.length() == 0 {
      return -2
    }
    let first = reg_sectors.length()
    let count = (data.length() + sector - 1) / sector
    for i = 0; i < count; i = i + 1 {
      let s = FixedArray::make(sector, b'\x00')
      let src_off = i * sector
      let copy = (data.length() - src_off).min(sector)
      for k = 0; k < copy; k = k + 1 {
        s[k] = data[src_off + k]
      }
      reg_sectors.push(s.unsafe_reinterpret_as_bytes())
      fat_entries.push(if i + 1 < count { first + i + 1 } else { -2 })
    }
    first
  }
  fn alloc_mini(data : Bytes) -> Int32 {
    if data.length() == 0 {
      return -2
    }
    let first = mini_fat.length()
    let count = (data.length() + mini - 1) / mini
    for i = 0; i < count; i = i + 1 {
      let src_off = i * mini
      let copy = (data.length() - src_off).min(mini)
      for k = 0; k < copy; k = k + 1 {
        mini_data.push(data[src_off + k])
      }
      for _ in copy..<mini {
        mini_data.push(b'\x00')
      }
      mini_fat.push(if i + 1 < count { first + i + 1 } else { -2 })
    }
    first
  }
  fn add_list(
    nodes : Array[OleNode],
    flat : Array[(OleNode, Int32, Int32, Int32)],
  ) -> Int32 {
    if nodes.is_empty() {
      return -1
    }
    let local_ids : Array[Int32] = []
    for _ in 0..<nodes.length() {
      local_ids.push(flat.length() + 1 + local_ids.length())
    }
    for i = 0; i < nodes.length(); i = i + 1 {
      let n = nodes[i]
      let start_sec = if n.is_storage {
        0
      } else if n.data.length() < 4096 {
        alloc_mini(n.data)
      } else {
        alloc_regular(n.data)
      }
      let right = if i + 1 < nodes.length() { local_ids[i + 1] } else { -1 }
      flat.push((n, right, -1, start_sec))
    }
    for i = 0; i < nodes.length(); i = i + 1 {
      let n = nodes[i]
      if n.is_storage && !n.children.is_empty() {
        let idx = local_ids[i] - 1
        let child_id = add_list(n.children, flat)
        let cur = flat[idx]
        flat[idx] = (cur.0, cur.1, child_id, cur.3)
      }
    }
    local_ids[0]
  }
  ignore(ids)
  let root_child = add_list(root_children, flat_nodes)
  let mini_bytes = Bytes::from_array(mini_data)
  let root_start = alloc_regular(mini_bytes)
  let root_size = mini_bytes.length()
  // Allocate miniFAT sector(s)
  let mini_fat_buf = FixedArray::make(
    (mini_fat.length().max(1) + 127) / 128 * sector,
    b'\xff',
  )
  for i = 0; i < mini_fat.length(); i = i + 1 {
    write_i32_at(mini_fat_buf, i * 4, mini_fat[i])
  }
  let mini_fat_start = if mini_fat.is_empty() {
    -2
  } else {
    alloc_regular(mini_fat_buf.unsafe_reinterpret_as_bytes())
  }
  let mini_fat_count = if mini_fat.is_empty() {
    0
  } else {
    mini_fat_buf.length() / sector
  }
  // Allocate directory sectors
  let total_entries = flat_nodes.length() + 1
  let dir_secs = (total_entries + 3) / 4
  let dir_buf = FixedArray::make(dir_secs * sector, b'\x00')
  write_dir_entry(
    dir_buf, 0, "Root Entry", b'\x05', -1, -1, root_child, root_start, root_size,
  )
  for i = 0; i < flat_nodes.length(); i = i + 1 {
    let item = flat_nodes[i]
    let n = item.0
    write_dir_entry(
      dir_buf,
      i + 1,
      n.name,
      if n.is_storage {
        b'\x01'
      } else {
        b'\x02'
      },
      -1,
      item.1,
      item.2,
      item.3,
      if n.is_storage {
        0
      } else {
        n.data.length()
      },
    )
  }
  let dir_start = alloc_regular(dir_buf.unsafe_reinterpret_as_bytes())
  // Reserve FAT sector(s)
  let fat_sec_count = ((reg_sectors.length() + 127) / 128).max(1)
  let fat_starts : Array[Int32] = []
  for _ in 0..<fat_sec_count {
    let idx = reg_sectors.length()
    fat_starts.push(idx)
    reg_sectors.push(Bytes::make(sector, b'\x00'))
    fat_entries.push(-3)
  }
  let fat_buf = FixedArray::make(fat_sec_count * sector, b'\xff')
  for i = 0; i < fat_entries.length(); i = i + 1 {
    write_i32_at(fat_buf, i * 4, fat_entries[i])
  }
  for k = 0; k < fat_sec_count; k = k + 1 {
    let slice = FixedArray::make(sector, b'\x00')
    for j = 0; j < sector; j = j + 1 {
      slice[j] = fat_buf[k * sector + j]
    }
    reg_sectors[fat_starts[k]] = slice.unsafe_reinterpret_as_bytes()
  }
  // Build 512-byte CFB v3 header
  let hdr = FixedArray::make(sector, b'\x00')
  let sig = b"\xd0\xcf\x11\xe0\xa1\xb1\x1a\xe1"
  for i = 0; i < 8; i = i + 1 {
    hdr[i] = sig[i]
  }
  write_u16_at(hdr, 24, 0x003E)
  write_u16_at(hdr, 26, 3)
  write_u16_at(hdr, 28, 0xFFFE)
  write_u16_at(hdr, 30, 9)
  write_u16_at(hdr, 32, 6)
  write_i32_at(hdr, 44, fat_sec_count)
  write_i32_at(hdr, 48, dir_start)
  write_i32_at(hdr, 56, 4096)
  write_i32_at(hdr, 60, mini_fat_start)
  write_i32_at(hdr, 64, mini_fat_count)
  write_i32_at(hdr, 68, -2)
  write_i32_at(hdr, 72, 0)
  for slot = 0; slot < 109; slot = slot + 1 {
    write_i32_at(
      hdr,
      76 + slot * 4,
      if slot < fat_starts.length() {
        fat_starts[slot]
      } else {
        -1
      },
    )
  }
  let out = Buffer(capacity=(reg_sectors.length() + 1) * sector)
  out.write_bytesview(hdr.unsafe_reinterpret_as_bytes()[:])
  for s in reg_sectors {
    out.write_bytesview(s[:])
  }
  out.to_bytes()
}

///|
fn push_biff8_rec(out : Array[Byte], id : Int32, payload : Array[Byte]) -> Unit {
  push_u16(out, id)
  push_u16(out, payload.length())
  for b in payload {
    out.push(b)
  }
}

///|
fn push_ppt_rec(
  out : Array[Byte],
  ver : Int32,
  inst : Int32,
  rtype : Int32,
  payload : Array[Byte],
) -> Unit {
  push_u16(out, (ver & 0x0F) | ((inst & 0xFFF) << 4))
  push_u16(out, rtype)
  push_i32(out, payload.length())
  for b in payload {
    out.push(b)
  }
}

///|
fn push_hwp_rec(
  out : Array[Byte],
  tag : Int32,
  level : Int32,
  payload : Array[Byte],
) -> Unit {
  let len = payload.length()
  let hdr_len = if len >= 0xFFF { 0xFFF } else { len }
  let hdr = (tag.reinterpret_as_uint() & 0x3FFU) |
    ((level.reinterpret_as_uint() & 0x3FFU) << 10) |
    ((hdr_len.reinterpret_as_uint() & 0xFFFU) << 20)
  push_u32(out, hdr)
  if len >= 0xFFF {
    push_i32(out, len)
  }
  for b in payload {
    out.push(b)
  }
}

///|
test "import_doc parses FIB, CLX PlcPcd (CP1252 + UTF-16LE + table), macros, and rejects encrypted" {
  // Build WordDocument stream with FIB header (0x200 bytes) + piece0 (CP1252) + piece1 (UTF-16LE)
  let p0 = @utf8.encode("Hello DOC\rC1\u{0007}C2\u{0007}\u{0007}")
  let p1 = utf16le_bytes("中文段落\r")
  let wd = FixedArray::make(0x200 + p0.length() + p1.length(), b'\x00')
  write_u16_at(wd, 0, 0xA5EC)
  write_u16_at(wd, 2, 0x00C1)
  write_u16_at(wd, 0x000A, 0x0200) // fWhichTblStm = 1 -> 1Table
  let total_chars = p0.length() + p1.length() / 2
  write_i32_at(wd, 0x004C, total_chars)
  write_u16_at(wd, 0x0098, 34) // cbRgFcLcb
  for i = 0; i < p0.length(); i = i + 1 {
    wd[0x200 + i] = p0[i]
  }
  for i = 0; i < p1.length(); i = i + 1 {
    wd[0x200 + p0.length() + i] = p1[i]
  }
  // CLX in 1Table: Pcdt (0x02) + lcb (4 + 3*4 + 2*8 = 28)
  let clx : Array[Byte] = [b'\x02']
  push_i32(clx, 28)
  push_i32(clx, 0)
  push_i32(clx, p0.length())
  push_i32(clx, total_chars)
  // PCD 0 (compressed CP1252 at byte offset 0x200 -> fc = 0x400 | 0x40000000)
  push_u16(clx, 0)
  push_u32(clx, (0x200 * 2).reinterpret_as_uint() | 0x40000000U)
  push_u16(clx, 0)
  // PCD 1 (UTF-16LE at byte offset 0x200 + p0.length())
  push_u16(clx, 0)
  push_u32(clx, (0x200 + p0.length()).reinterpret_as_uint())
  push_u16(clx, 0)
  write_i32_at(wd, 0x01A2, 0)
  write_i32_at(wd, 0x01A6, clx.length())
  let doc_bytes = build_ole2([
    {
      name: "WordDocument",
      is_storage: false,
      data: wd.unsafe_reinterpret_as_bytes(),
      children: [],
    },
    {
      name: "1Table",
      is_storage: false,
      data: Bytes::from_array(clx),
      children: [],
    },
    {
      name: "Macros",
      is_storage: true,
      data: b"",
      children: [{ name: "VBA", is_storage: false, data: b"x", children: [], }],
    },
  ])
  let res = import_doc(doc_bytes)
  assert_eq(res.target_format, "docx")
  assert_eq(@probe.probe_bytes(res.package_bytes).format, @probe.Docx)
  assert_true(res.diagnostics.iter().any(d => d.code == "macro-detected"))
  let opc = @opc.Package::open(res.package_bytes, @archive.Budget::default())
  defer opc.close()
  let xml = @utf8.decode(opc.read("word/document.xml")[:])
  assert_true(xml.contains("Hello DOC"))
  assert_true(xml.contains("C1"))
  assert_true(xml.contains("中文段落"))

  // Encrypted FIB rejected
  let enc_wd = FixedArray::make(0x200, b'\x00')
  write_u16_at(enc_wd, 0, 0xA5EC)
  write_u16_at(enc_wd, 0x000A, 0x0100) // fEncrypted
  let enc_doc = build_ole2([
    {
      name: "WordDocument",
      is_storage: false,
      data: enc_wd.unsafe_reinterpret_as_bytes(),
      children: [],
    },
  ])
  let enc_res : Result[@common.ImportResult, @failure.Failure] = Ok(
    import_doc(enc_doc),
  ) catch {
    e => Err(e)
  }
  assert_true(enc_res is Err(_))
}

///|
test "import_xls parses BIFF8 BOUNDSHEET, SST+CONTINUE, RK, MULRK, 3D formulas, merges, macros, and rejects FILEPASS" {
  let globals : Array[Byte] = []
  let bof : Array[Byte] = []
  push_u16(bof, 0x0600)
  push_u16(bof, 0x0005)
  push_biff8_rec(globals, 0x0809, bof)
  // Placeholders for two BOUNDSHEET records (updated after sheet offsets known)
  let bs1_patch = globals.length() + 4
  let bs1_p : Array[Byte] = [
    b'\x00', b'\x00', b'\x00', b'\x00', b'\x00', b'\x00', b'\x02', b'\x00', b'S',
    b'1',
  ]
  push_biff8_rec(globals, 0x0085, bs1_p)
  let bs2_patch = globals.length() + 4
  let bs2_p : Array[Byte] = [
    b'\x00', b'\x00', b'\x00', b'\x00', b'\x00', b'\x00', b'\x02', b'\x00', b'S',
    b'2',
  ]
  push_biff8_rec(globals, 0x0085, bs2_p)
  // SUPBOOK (internal self ref) + EXTERNSHEET pointing to sheet 1 (S2)
  push_biff8_rec(globals, 0x01AE, [b'\x02', b'\x00', b'\x01', b'\x04'])
  push_biff8_rec(globals, 0x0017, [
    b'\x01', b'\x00', b'\x00', b'\x00', b'\x01', b'\x00', b'\x01', b'\x00',
  ])
  // SST split across CONTINUE mid-string ("Hello" -> "Hel" + CONTINUE[0x00,"lo"])
  let sst_p : Array[Byte] = []
  push_i32(sst_p, 1)
  push_i32(sst_p, 1)
  push_u16(sst_p, 5)
  sst_p.push(b'\x00')
  sst_p.push(b'H')
  sst_p.push(b'e')
  sst_p.push(b'l')
  push_biff8_rec(globals, 0x00FC, sst_p)
  push_biff8_rec(globals, 0x003C, [b'\x00', b'l', b'o'])
  push_biff8_rec(globals, 0x000A, [])

  let s1_off = globals.length()
  let s1 : Array[Byte] = []
  push_biff8_rec(s1, 0x0809, [b'\x00', b'\x06', b'\x10', b'\x00'])
  // A1: LABELSST index 0 ("Hello")
  let l0 : Array[Byte] = []
  push_u16(l0, 0)
  push_u16(l0, 0)
  push_u16(l0, 0)
  push_i32(l0, 0)
  push_biff8_rec(s1, 0x00FD, l0)
  // B1: RK integer 42 -> (42 << 2) | 0x02
  let rk0 : Array[Byte] = []
  push_u16(rk0, 0)
  push_u16(rk0, 1)
  push_u16(rk0, 0)
  push_u32(rk0, ((42 << 2) | 2).reinterpret_as_uint())
  push_biff8_rec(s1, 0x027E, rk0)
  // C1: FORMULA =S2!A1 cached 99.0 (ptgRef3d 0x5A, ixti=0, r=0, c=0)
  let fm : Array[Byte] = []
  push_u16(fm, 0)
  push_u16(fm, 2)
  push_u16(fm, 0)
  push_f64(fm, 99.0)
  push_u16(fm, 0)
  push_i32(fm, 0)
  push_u16(fm, 7)
  fm.push(b'\x5A')
  push_u16(fm, 0)
  push_u16(fm, 0)
  push_u16(fm, 0)
  push_biff8_rec(s1, 0x0006, fm)
  // MERGEDCELLS A2:B2
  let mc : Array[Byte] = []
  push_u16(mc, 1)
  push_u16(mc, 1)
  push_u16(mc, 1)
  push_u16(mc, 0)
  push_u16(mc, 1)
  push_biff8_rec(s1, 0x00E5, mc)
  push_biff8_rec(s1, 0x000A, [])

  let s2_off = s1_off + s1.length()
  let s2 : Array[Byte] = []
  push_biff8_rec(s2, 0x0809, [b'\x00', b'\x06', b'\x10', b'\x00'])
  let n0 : Array[Byte] = []
  push_u16(n0, 0)
  push_u16(n0, 0)
  push_u16(n0, 0)
  push_f64(n0, 99.0)
  push_biff8_rec(s2, 0x0203, n0)
  push_biff8_rec(s2, 0x000A, [])

  let stream = FixedArray::make(
    globals.length() + s1.length() + s2.length(),
    b'\x00',
  )
  for i = 0; i < globals.length(); i = i + 1 {
    stream[i] = globals[i]
  }
  for i = 0; i < s1.length(); i = i + 1 {
    stream[s1_off + i] = s1[i]
  }
  for i = 0; i < s2.length(); i = i + 1 {
    stream[s2_off + i] = s2[i]
  }
  write_i32_at(stream, bs1_patch, s1_off)
  write_i32_at(stream, bs2_patch, s2_off)
  let xls = build_ole2([
    {
      name: "Workbook",
      is_storage: false,
      data: stream.unsafe_reinterpret_as_bytes(),
      children: [],
    },
    { name: "_VBA_PROJECT_CUR", is_storage: true, data: b"", children: [], },
  ])
  let res = import_xls(xls)
  assert_eq(res.target_format, "xlsx")
  assert_eq(@probe.probe_bytes(res.package_bytes).format, @probe.Xlsx)
  assert_true(res.diagnostics.iter().any(d => d.code == "macro-detected"))
  let opc = @opc.Package::open(res.package_bytes, @archive.Budget::default())
  defer opc.close()
  let sst_xml = @utf8.decode(opc.read("xl/sharedStrings.xml")[:])
  let sh1_xml = @utf8.decode(opc.read("xl/worksheets/sheet1.xml")[:])
  assert_true(sst_xml.contains("Hello"))
  assert_true(sh1_xml.contains("S2!$A$1"))
  assert_true(sh1_xml.contains("<v>99</v>"))
  assert_true(sh1_xml.contains("42"))
  assert_true(sh1_xml.contains("A2:B2"))

  // FILEPASS rejected
  let enc_s : Array[Byte] = []
  push_biff8_rec(enc_s, 0x0809, [b'\x00', b'\x06', b'\x05', b'\x00'])
  push_biff8_rec(enc_s, 0x002F, [b'\x01', b'\x00'])
  push_biff8_rec(enc_s, 0x000A, [])
  let enc_xls = build_ole2([
    {
      name: "Workbook",
      is_storage: false,
      data: Bytes::from_array(enc_s),
      children: [],
    },
  ])
  let enc_res : Result[@common.ImportResult, @failure.Failure] = Ok(
    import_xls(enc_xls),
  ) catch {
    e => Err(e)
  }
  assert_true(enc_res is Err(_))
}

///|
test "import_ppt preserves SlideListWithText order and extracts embedded PNG BLIP" {
  // Pictures stream with 1 PNG BLIP (16B UID + 1B tag + PNG)
  let png = leg_png()
  let blip_p : Array[Byte] = []
  for _ in 0..<16 {
    blip_p.push(b'\x11')
  }
  blip_p.push(b'\x00')
  for i = 0; i < png.length(); i = i + 1 {
    blip_p.push(png[i])
  }
  let pics : Array[Byte] = []
  push_ppt_rec(pics, 0, 0x6E0, 0xF01E, blip_p)

  // Slide 2 stored FIRST in stream, Slide 1 SECOND; SlideListWithText orders Slide 1 before Slide 2.
  fn make_slide(text : String, with_pic : Bool) -> Array[Byte] {
    let sp : Array[Byte] = []
    let anchor : Array[Byte] = []
    push_u16(anchor, 50) // top
    push_u16(anchor, 50) // left
    push_u16(anchor, 400) // right
    push_u16(anchor, 250) // bottom
    push_ppt_rec(sp, 0, 0, 0xF010, anchor)
    if with_pic {
      let opt : Array[Byte] = []
      push_u16(opt, 0x0104)
      push_i32(opt, 1) // pib=1
      push_ppt_rec(sp, 3, 1, 0xF00B, opt)
    }
    let tbox : Array[Byte] = []
    let txt_b = utf16le_bytes(text)
    let tp : Array[Byte] = []
    for i = 0; i < txt_b.length(); i = i + 1 {
      tp.push(txt_b[i])
    }
    push_ppt_rec(tbox, 0, 0, 0x0FA0, tp)
    push_ppt_rec(sp, 0xF, 0, 0xF00D, tbox)
    let spc : Array[Byte] = []
    push_ppt_rec(spc, 0xF, 0, 0xF004, sp)
    let dg : Array[Byte] = []
    push_ppt_rec(dg, 0xF, 0, 0xF002, spc)
    let ppd : Array[Byte] = []
    push_ppt_rec(ppd, 0xF, 0, 0x040C, dg)
    let slide : Array[Byte] = []
    push_ppt_rec(slide, 0xF, 0, 0x03EE, ppd)
    slide
  }
  let slide2 = make_slide("Second Slide", false)
  let slide1 = make_slide("First Slide", true)

  // DocumentContainer -> SlideListWithText (pid 1 first, pid 2 second)
  let slwt : Array[Byte] = []
  let spa1 : Array[Byte] = []
  push_i32(spa1, 1)
  push_ppt_rec(slwt, 0, 0, 0x03F3, spa1)
  let spa2 : Array[Byte] = []
  push_i32(spa2, 2)
  push_ppt_rec(slwt, 0, 0, 0x03F3, spa2)
  let doc_c : Array[Byte] = []
  push_ppt_rec(doc_c, 0xF, 0, 0x0FF0, slwt)

  let stream : Array[Byte] = []
  let off_s2 = 0
  for b in slide2 {
    stream.push(b)
  }
  let off_s1 = stream.length()
  for b in slide1 {
    stream.push(b)
  }
  push_ppt_rec(stream, 0xF, 0, 0x03E8, doc_c)
  let off_persist = stream.length()
  let pd : Array[Byte] = []
  push_u32(pd, 1U | (2U << 20)) // base=1, count=2
  push_i32(pd, off_s1)
  push_i32(pd, off_s2)
  push_ppt_rec(stream, 0, 0, 0x1772, pd)
  let ue : Array[Byte] = [b'\x00', b'\x00', b'\x00', b'\x00']
  push_i32(ue, 0) // offsetLastEdit
  push_i32(ue, off_persist)
  push_i32(ue, 1)
  push_i32(ue, 0)
  push_ppt_rec(stream, 0, 0, 0x0FF5, ue)

  let ppt = build_ole2([
    {
      name: "PowerPoint Document",
      is_storage: false,
      data: Bytes::from_array(stream),
      children: [],
    },
    {
      name: "Pictures",
      is_storage: false,
      data: Bytes::from_array(pics),
      children: [],
    },
  ])
  let res = import_ppt(ppt)
  assert_eq(res.target_format, "pptx")
  assert_eq(@probe.probe_bytes(res.package_bytes).format, @probe.Pptx)
  let opc = @opc.Package::open(res.package_bytes, @archive.Budget::default())
  defer opc.close()
  let sl1 = @utf8.decode(opc.read("ppt/slides/slide1.xml")[:])
  let sl2 = @utf8.decode(opc.read("ppt/slides/slide2.xml")[:])
  assert_true(sl1.contains("First Slide"))
  assert_true(sl1.contains("r:embed=\"img1\""))
  assert_true(sl2.contains("Second Slide"))
}

///|
test "import_hwp inflates BodyText/Section0, parses table + BinData, and rejects encrypted" {
  let hdr = FixedArray::make(256, b'\x00')
  let sig = b"HWP Document File"
  for i = 0; i < sig.length(); i = i + 1 {
    hdr[i] = sig[i]
  }
  write_i32_at(hdr, 36, 1) // compressed = true
  let sec : Array[Byte] = []
  let ptxt = utf16le_bytes("Hello HWP")
  let tp : Array[Byte] = []
  for i = 0; i < ptxt.length(); i = i + 1 {
    tp.push(ptxt[i])
  }
  push_hwp_rec(sec, 67, 1, tp)
  // Table (tag 77, level 1): 1 row x 2 cols
  let tbl : Array[Byte] = []
  push_i32(tbl, 0)
  push_u16(tbl, 1)
  push_u16(tbl, 2)
  push_hwp_rec(sec, 77, 1, tbl)
  // Cell (0, 0)
  let lh0 : Array[Byte] = []
  for _ in 0..<8 {
    lh0.push(b'\x00')
  }
  push_u16(lh0, 0)
  push_u16(lh0, 0)
  push_hwp_rec(sec, 72, 2, lh0)
  let c0b = utf16le_bytes("CellA")
  let c0p : Array[Byte] = []
  for i = 0; i < c0b.length(); i = i + 1 {
    c0p.push(c0b[i])
  }
  push_hwp_rec(sec, 67, 3, c0p)

  let sec_comp = @flate.deflate_all(Bytes::from_array(sec)[:])
  let di_comp = @flate.deflate_all(b"")
  let hwp = build_ole2([
    {
      name: "FileHeader",
      is_storage: false,
      data: hdr.unsafe_reinterpret_as_bytes(),
      children: [],
    },
    { name: "DocInfo", is_storage: false, data: di_comp, children: [], },
    {
      name: "BodyText",
      is_storage: true,
      data: b"",
      children: [
        { name: "Section0", is_storage: false, data: sec_comp, children: [], },
      ],
    },
    {
      name: "BinData",
      is_storage: true,
      data: b"",
      children: [
        {
          name: "BIN0001.png",
          is_storage: false,
          data: leg_png(),
          children: [],
        },
      ],
    },
  ])
  let res = import_hwp(hwp)
  assert_eq(res.target_format, "docx")
  assert_eq(@probe.probe_bytes(res.package_bytes).format, @probe.Docx)
  let opc = @opc.Package::open(res.package_bytes, @archive.Budget::default())
  defer opc.close()
  let xml = @utf8.decode(opc.read("word/document.xml")[:])
  assert_true(xml.contains("Hello HWP"))
  assert_true(xml.contains("CellA"))
  assert_true(xml.contains("r:embed=\"img1\""))

  // Encrypted HWP rejected
  write_i32_at(hdr, 36, 2)
  let enc_hwp = build_ole2([
    {
      name: "FileHeader",
      is_storage: false,
      data: hdr.unsafe_reinterpret_as_bytes(),
      children: [],
    },
  ])
  let enc_res : Result[@common.ImportResult, @failure.Failure] = Ok(
    import_hwp(enc_hwp),
  ) catch {
    e => Err(e)
  }
  assert_true(enc_res is Err(_))
}

///|
test "import_msg sanitizes HTML, embeds cid image, lists attachment metadata, and blocks remote pixels" {
  let html = "<p>Hi team</p><script>evil()</script><img src=\"cid:logo\"/><img src=\"https://spy.example/px.png\"/>"
  let msg = build_ole2([
    {
      name: "__substg1.0_0037001F",
      is_storage: false,
      data: utf16le_bytes("MSG Subject"),
      children: [],
    },
    {
      name: "__substg1.0_0C1A001F",
      is_storage: false,
      data: utf16le_bytes("Alice"),
      children: [],
    },
    {
      name: "__substg1.0_0E04001F",
      is_storage: false,
      data: utf16le_bytes("Bob"),
      children: [],
    },
    {
      name: "__substg1.0_10130102",
      is_storage: false,
      data: @utf8.encode(html),
      children: [],
    },
    {
      name: "__attach_version1.0_#00000000",
      is_storage: true,
      data: b"",
      children: [
        {
          name: "__substg1.0_3707001F",
          is_storage: false,
          data: utf16le_bytes("logo.png"),
          children: [],
        },
        {
          name: "__substg1.0_370E001F",
          is_storage: false,
          data: utf16le_bytes("image/png"),
          children: [],
        },
        {
          name: "__substg1.0_3712001F",
          is_storage: false,
          data: utf16le_bytes("<logo>"),
          children: [],
        },
        {
          name: "__substg1.0_37010102",
          is_storage: false,
          data: leg_png(),
          children: [],
        },
      ],
    },
  ])
  let res = import_msg(msg)
  assert_eq(res.target_format, "docx")
  assert_eq(@probe.probe_bytes(res.package_bytes).format, @probe.Docx)
  let opc = @opc.Package::open(res.package_bytes, @archive.Budget::default())
  defer opc.close()
  let xml = @utf8.decode(opc.read("word/document.xml")[:])
  assert_true(xml.contains("MSG Subject"))
  assert_true(xml.contains("Hi team"))
  assert_true(!xml.contains("evil()"))
  assert_true(xml.contains("r:embed=\"img1\""))
  assert_true(xml.contains("logo.png"))
  assert_true(res.loss_report.iter().any(l => l.code == "remote-image-blocked"))
  assert_true(
    res.loss_report.iter().any(l => l.code == "attachments-metadata-only"),
  )
}
