///|
#derive(Eq, Debug)
pub(all) struct FontPermissions {
  display_source : Bool
  edit_new_text : Bool
  embed_subset : Bool
  embed_full_single_face : Bool
  embed_native_bitmap : Bool
  redaction_rebuild : Bool
  read_only_annotation : Bool
}

///|
pub fn FontPermissions::all_allowed() -> FontPermissions {
  {
    display_source: true,
    edit_new_text: true,
    embed_subset: true,
    embed_full_single_face: true,
    embed_native_bitmap: true,
    redaction_rebuild: true,
    read_only_annotation: false,
  }
}

///|
pub fn FontPermissions::none() -> FontPermissions {
  {
    display_source: false,
    edit_new_text: false,
    embed_subset: false,
    embed_full_single_face: false,
    embed_native_bitmap: false,
    redaction_rebuild: false,
    read_only_annotation: false,
  }
}

///|
pub fn FontPermissions::display_only() -> FontPermissions {
  {
    display_source: true,
    edit_new_text: false,
    embed_subset: false,
    embed_full_single_face: false,
    embed_native_bitmap: false,
    redaction_rebuild: false,
    read_only_annotation: false,
  }
}

///|
pub fn FontPermissions::intersect(
  self : FontPermissions,
  other : FontPermissions,
) -> FontPermissions {
  {
    display_source: self.display_source && other.display_source,
    edit_new_text: self.edit_new_text && other.edit_new_text,
    embed_subset: self.embed_subset && other.embed_subset,
    embed_full_single_face: self.embed_full_single_face &&
    other.embed_full_single_face,
    embed_native_bitmap: self.embed_native_bitmap && other.embed_native_bitmap,
    redaction_rebuild: self.redaction_rebuild && other.redaction_rebuild,
    read_only_annotation: self.read_only_annotation ||
    other.read_only_annotation,
  }
}

///|
/// Computes font permissions from OpenType `OS/2` version and raw `fsType` bits.
/// Returns `(permissions, diagnostics)`.
pub fn font_permissions_from_os2(
  os2_version : Int32?,
  fs_type_raw : Int32?,
  is_collection~ : Bool = false,
) -> (FontPermissions, Array[String]) {
  let diagnostics : Array[String] = []
  guard os2_version is Some(version) && fs_type_raw is Some(raw_input) else {
    diagnostics.push("os2-missing")
    return (FontPermissions::display_only(), diagnostics)
  }
  if raw_input < 0 || raw_input > 0xFFFF {
    diagnostics.push("os2-fstype-out-of-range")
  }
  let raw = raw_input & 0xFFFF
  if version <= 1 && (raw & 0xFFF0) != 0 {
    diagnostics.push("os2-v0-v1-ignored-upper-bits")
  }
  if version >= 2 && (raw & 0xFC00) != 0 {
    diagnostics.push("os2-reserved-bits-set")
  }
  let usage = raw & 0x000F
  if (usage & 0x0001) != 0 {
    diagnostics.push("os2-reserved-bit0-set")
  }
  let has_restricted = (usage & 0x0002) != 0
  let has_preview = (usage & 0x0004) != 0
  let has_editable = (usage & 0x0008) != 0
  let usage_count = (if has_restricted { 1 } else { 0 }) +
    (if has_preview { 1 } else { 0 }) +
    (if has_editable { 1 } else { 0 })
  if usage_count > 1 {
    diagnostics.push("os2-multiple-usage-bits")
  }
  let flags = if version <= 1 { 0 } else { raw & 0x0300 }
  let no_subsetting = (flags & 0x0100) != 0
  let bitmap_only = (flags & 0x0200) != 0
  let mut display_source = true
  let mut edit_new_text = true
  let mut embed_subset = true
  let mut embed_full_single_face = true
  let mut embed_native_bitmap = true
  let mut redaction_rebuild = true
  let mut read_only_annotation = false
  if has_restricted {
    display_source = false
    edit_new_text = false
    embed_subset = false
    embed_full_single_face = false
    embed_native_bitmap = false
    redaction_rebuild = false
  } else if has_preview {
    edit_new_text = false
    redaction_rebuild = false
    read_only_annotation = true
  }
  if no_subsetting {
    embed_subset = false
    redaction_rebuild = false
    if is_collection {
      embed_full_single_face = false
      diagnostics.push("os2-no-subsetting-collection-blocked")
    }
  }
  if bitmap_only {
    embed_subset = false
    embed_full_single_face = false
    redaction_rebuild = false
  }
  (
    {
      display_source,
      edit_new_text,
      embed_subset,
      embed_full_single_face,
      embed_native_bitmap,
      redaction_rebuild,
      read_only_annotation,
    },
    diagnostics,
  )
}

///|
pub fn effective_permissions(
  font : FontPermissions,
  source_license : FontPermissions,
  host_policy : FontPermissions,
  output_caps : FontPermissions,
) -> FontPermissions {
  font.intersect(source_license).intersect(host_policy).intersect(output_caps)
}
