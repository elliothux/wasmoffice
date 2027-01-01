///|
fn hex_value(cu : UInt16) -> Int32 {
  if cu >= '0' && cu <= '9' {
    cu.to_int() - 48
  } else if cu >= 'A' && cu <= 'F' {
    cu.to_int() - 55
  } else if cu >= 'a' && cu <= 'f' {
    cu.to_int() - 87
  } else {
    -1
  }
}

///|
fn is_part_iri_char(ch : Char) -> Bool {
  let v = ch.to_int()
  (v >= 0xa0 && v <= 0xd7ff) ||
  (v >= 0xf900 && v <= 0xfdcf) ||
  (v >= 0xfdf0 && v <= 0xffef) ||
  (
    ((v >= 0x10000 && v <= 0xdfffd) || (v >= 0xe1000 && v <= 0xefffd)) &&
    (v & 0xffff) <= 0xfffd
  )
}

///|
/// Validate an ECMA-376 OPC part name (without a leading `/`, except `[Content_Types].xml`).
pub fn validate_part_name(name : String) -> Unit raise @base.CoreError {
  if name == "[Content_Types].xml" {
    return
  }
  guard !name.is_empty() && !name.has_prefix("/") && !name.has_suffix("/") else {
    raise @base.InvalidTarget(reason="invalid OPC part name: \{name}")
  }
  guard !name.contains("\\") && !name.contains("\u0000") else {
    raise @base.InvalidTarget(
      reason="forbidden character in OPC part name: \{name}",
    )
  }
  for segment in name.split("/") {
    guard !segment.is_empty() &&
      segment != "." &&
      segment != ".." &&
      !segment.has_suffix(".") else {
      raise @base.InvalidTarget(reason="invalid OPC part segment in: \{name}")
    }
  }
  let decoded : Array[Byte] = []
  let len = name.length()
  let mut i = 0
  while i < len {
    let cu = name[i]
    if cu == '%' {
      guard len - i >= 3 else {
        raise @base.InvalidTarget(
          reason="truncated percent-escape in OPC part name: \{name}",
        )
      }
      let hi = hex_value(name[i + 1])
      let lo = hex_value(name[i + 2])
      guard hi >= 0 && lo >= 0 else {
        raise @base.InvalidTarget(
          reason="invalid percent-escape in OPC part name: \{name}",
        )
      }
      let b = hi * 16 + lo
      guard !(b == 47 ||
        b == 92 ||
        b == 46 ||
        b == 45 ||
        b == 95 ||
        b == 126 ||
        (b >= 48 && b <= 57) ||
        (b >= 65 && b <= 90) ||
        (b >= 97 && b <= 122)) else {
        raise @base.InvalidTarget(
          reason="noncanonical or escaped separator in OPC part name: \{name}",
        )
      }
      decoded.push(b.to_byte())
      i += 3
    } else if cu >= 0xa0 {
      guard name.get_char(i) is Some(ch) && is_part_iri_char(ch) else {
        raise @base.InvalidTarget(
          reason="invalid IRI character in OPC part name: \{name}",
        )
      }
      let step = if ch.to_int() > 0xffff { 2 } else { 1 }
      for byte in @utf8.encode(name[i:i + step]) {
        decoded.push(byte)
      }
      i += step
    } else {
      let ok = (cu >= 'a' && cu <= 'z') ||
        (cu >= 'A' && cu <= 'Z') ||
        (cu >= '0' && cu <= '9') ||
        cu == '/' ||
        cu == '!' ||
        cu == '$' ||
        cu == '&' ||
        cu == '\'' ||
        cu == '(' ||
        cu == ')' ||
        cu == '+' ||
        cu == ',' ||
        cu == '-' ||
        cu == '.' ||
        cu == ';' ||
        cu == '=' ||
        cu == '@' ||
        cu == '_' ||
        cu == '~'
      guard ok else {
        raise @base.InvalidTarget(
          reason="invalid URI character in OPC part name: \{name}",
        )
      }
      decoded.push(cu.to_int().to_byte())
      i += 1
    }
  }
  ignore(
    @utf8.decode(Bytes::from_array(decoded)) catch {
      _ =>
        raise @base.InvalidTarget(
          reason="invalid UTF-8 sequence in OPC part name: \{name}",
        )
    },
  )
}

///|
/// Normalize an OPC part name to its case-insensitive lookup key (stripping an optional leading `/`).
pub fn normalize_part_name(name : String) -> String raise @base.CoreError {
  let stripped = if name.has_prefix("/") { name[1:].to_owned() } else { name }
  validate_part_name(stripped)
  stripped.to_lower()
}

///|
/// Return the OPC `.rels` part path that owns relationships for `owner` (`""` for package root).
pub fn rels_path_for_part(owner : String) -> String raise @base.CoreError {
  if owner.is_empty() || owner == "/" {
    return "_rels/.rels"
  }
  let stripped = if owner.has_prefix("/") {
    owner[1:].to_owned()
  } else {
    owner
  }
  validate_part_name(stripped)
  let segments = stripped.split("/").map(s => s.to_owned()).collect()
  let leaf = segments.pop().unwrap()
  segments.push("_rels")
  segments.push(leaf + ".rels")
  segments.join("/")
}

///|
/// Return the logical owner part name for a `.rels` path (`""` for `_rels/.rels`, `None` if invalid).
pub fn owner_for_rels_path(rels_path : String) -> String? {
  let lower = rels_path.to_lower()
  if !lower.has_suffix(".rels") {
    return None
  }
  if lower == "_rels/.rels" {
    return Some("")
  }
  let segments = rels_path.split("/").map(s => s.to_owned()).collect()
  if segments.length() < 2 {
    return None
  }
  let leaf = segments.pop().unwrap()
  let rels_dir = segments.pop().unwrap()
  if rels_dir.to_lower() != "_rels" || leaf.length() <= 5 {
    return None
  }
  segments.push(leaf[:leaf.length() - 5].to_owned())
  Some(segments.join("/"))
}

///|
/// Resolve an internal relationship `target` relative to `owner` (`""` for package root).
pub fn resolve_target(
  owner : String,
  target : String,
) -> String raise @base.CoreError {
  guard !target.is_empty() &&
    !target.contains(":") &&
    !target.contains("?") &&
    !target.contains("#") &&
    !target.contains("\\") &&
    !target.has_prefix("//") else {
    raise @base.InvalidTarget(
      reason="invalid internal OPC relationship target '\{target}' in '\{owner}'",
    )
  }
  let segments : Array[String] = []
  if !target.has_prefix("/") && !owner.is_empty() {
    let parent = owner.split("/").map(s => s.to_owned()).collect()
    ignore(parent.pop())
    for seg in parent {
      segments.push(seg)
    }
  }
  let body = if target.has_prefix("/") { target[1:].to_owned() } else { target }
  for segment in body.split("/") {
    if segment == ".." {
      guard segments.pop() is Some(_) else {
        raise @base.InvalidTarget(
          reason="OPC relationship target '\{target}' escapes package root from '\{owner}'",
        )
      }
    } else if segment != "." {
      segments.push(segment.to_owned())
    }
  }
  let resolved = segments.join("/")
  validate_part_name(resolved)
  resolved
}
