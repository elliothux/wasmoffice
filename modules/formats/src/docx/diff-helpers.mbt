///|
fn is_ws_grapheme(g : String) -> Bool {
  g == " " || g == "\t" || g == "\n" || g == "\r" || g == "\u00a0"
}

///|
fn coalesce_tiny_text_gaps(
  raw : Array[AlignStep],
  lg : Array[String],
  rg : Array[String],
) -> Array[AlignStep] {
  let out : Array[AlignStep] = []
  let mut i = 0
  while i < raw.length() {
    match raw[i] {
      Gap(l0, l1, r0, r1, u1) => {
        let mut cur_l1 = l1
        let mut cur_r1 = r1
        let mut cur_u = u1
        let mut j = i + 1
        while j + 1 < raw.length() {
          match (raw[j], raw[j + 1]) {
            (Match(ml, mr), Gap(_, nl1, _, nr1, nu)) if ml == cur_l1 &&
              mr == cur_r1 &&
              ml < lg.length() &&
              mr < rg.length() &&
              !is_ws_grapheme(lg[ml]) &&
              lg[ml].length() == 1 &&
              (nl1 > ml || nr1 > mr) => {
              cur_l1 = nl1
              cur_r1 = nr1
              cur_u = cur_u || nu
              j += 2
            }
            _ => break
          }
        }
        out.push(Gap(l0, cur_l1, r0, cur_r1, cur_u))
        i = j
      }
      step => {
        out.push(step)
        i += 1
      }
    }
  }
  out
}

///|
fn diff_bytes_hash(bytes : Bytes) -> String {
  let mut h1 = 0xcbf29ce484222325UL
  let mut h2 = 0x84222325cbf29ce4UL
  let prime = 0x100000001b3UL
  for i = 0; i < bytes.length(); i = i + 1 {
    let b = bytes[i].to_int().to_uint64()
    h1 = (h1 ^ b) * prime
    h2 = (h2 ^ (b + i.to_uint64() * 31UL)) * prime
  }
  "\{bytes.length()}:\{h1}:\{h2}"
}

///|
fn Session::part_image_rels(
  self : Session,
  owner : String,
) -> Map[String, (String, Bool)] {
  let out : Map[String, (String, Bool)] = Map([])
  for rel in (self.relationships() catch { _ => [] }) {
    if rel.owner == owner && rel.kind == running_rel_uri + "/image" {
      out[rel.id] = (rel.target, rel.external)
    }
  }
  out
}

///|
fn diff_media_digest(session : Session, target : String) -> String? {
  let bytes : Bytes? = match session.media.get(target) {
    Some(b) => Some(b)
    None =>
      try Some(session.opc.read(target)) catch {
        _ => None
      } noraise {
        v => v
      }
  }
  bytes.map(diff_bytes_hash)
}

///|
fn drawing_diff_signature(
  session : Session,
  image_rels : Map[String, (String, Bool)],
  tree : WordTree,
  drawing_id : Int32,
) -> (String, Bool) {
  let alt = extract_drawing_alt_text(tree, drawing_id).unwrap_or("")
  let has_pic = drawing_has_picture(tree, drawing_id)
  let rel_uri = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
  let mut ext = ""
  let media_parts : Array[String] = []
  let mut unrefined = false
  for id in tree.descendants(drawing_id) {
    let n = tree.nodes[id]
    if ext.is_empty() && (n.name == "extent" || n.name == "ext") {
      let cx = n.attribute("cx").unwrap_or("")
      let cy = n.attribute("cy").unwrap_or("")
      if !cx.is_empty() || !cy.is_empty() {
        ext = "\{cx}x\{cy}"
      }
    }
    if n.name == "blip" || n.name == "imagedata" {
      let rel_id = match n.attribute("embed", uri=rel_uri) {
        Some(v) => Some(v)
        None =>
          match n.attribute("id", uri=rel_uri) {
            Some(v) => Some(v)
            None => n.attribute("link", uri=rel_uri)
          }
      }
      if rel_id is Some(rid) {
        match image_rels.get(rid) {
          Some((target, external)) =>
            if external {
              unrefined = true
              media_parts.push("external:\{target}")
            } else {
              match diff_media_digest(session, target) {
                Some(digest) => media_parts.push("\{target}#\{digest}")
                None => {
                  unrefined = true
                  media_parts.push("unreadable:\{target}")
                }
              }
            }
          None => {
            unrefined = true
            media_parts.push("missing:\{rid}")
          }
        }
      }
    }
  }
  if has_pic && media_parts.is_empty() {
    unrefined = true
  }
  let media_sig = media_parts.join(",")
  (
    "drawing(pic=\{has_pic},ext=\{ext},alt=\{alt},media=\{media_sig})",
    unrefined,
  )
}
