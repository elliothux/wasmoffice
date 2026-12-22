///|
#derive(ToJson, Eq, Debug)
pub(all) struct PdfPermissions {
  encrypted : Bool
  can_copy : Bool
  can_extract : Bool
  can_edit : Bool
  can_annotate : Bool
  can_fill_forms : Bool
  can_assemble : Bool
  certified : Bool
  signed : Bool
}

///|
pub extend PdfPermissions with ToJson::{to_json}

///|
pub extend PdfPermissions with Eq::{equal, not_equal}

///|
pub extend PdfPermissions with Debug::{to_repr}

///|
pub fn PdfPermissions::unencrypted(
  certified~ : Bool = false,
  signed~ : Bool = false,
) -> PdfPermissions {
  {
    encrypted: false,
    can_copy: true,
    can_extract: true,
    can_edit: true,
    can_annotate: true,
    can_fill_forms: true,
    can_assemble: true,
    certified,
    signed,
  }
}

///|
pub fn PdfPermissions::restricted(
  encrypted~ : Bool = true,
  certified~ : Bool = false,
  signed~ : Bool = false,
) -> PdfPermissions {
  {
    encrypted,
    can_copy: false,
    can_extract: false,
    can_edit: false,
    can_annotate: false,
    can_fill_forms: false,
    can_assemble: false,
    certified,
    signed,
  }
}

///|
/// Parse ISO 32000-1 Table 22 `/Encrypt` `/P` integer bitmask.
pub fn PdfPermissions::from_p_mask(
  p : Int32,
  certified~ : Bool = false,
  signed~ : Bool = false,
) -> PdfPermissions {
  {
    encrypted: true,
    can_copy: (p & 0x10) != 0,
    can_extract: (p & 0x200) != 0,
    can_edit: (p & 0x08) != 0,
    can_annotate: (p & 0x20) != 0,
    can_fill_forms: (p & 0x100) != 0,
    can_assemble: (p & 0x400) != 0,
    certified,
    signed,
  }
}

///|
fn pdf_encrypt_p_mask(document : @pdflite.PdfDocument) -> Int32? {
  if document.saved_encryption is Some(saved) {
    return Some(saved.values.permissions)
  }
  let enc_ref = raw(document.trailer_dict(), "Encrypt")
  if enc_ref == @syntax.PdfNull {
    return None
  }
  let enc = resolve(document, enc_ref) catch { _ => return None }
  let p_obj = get(document, enc, "P") catch { _ => return None }
  match p_obj {
    PdfInteger(p) => Some(p)
    _ => None
  }
}

///|
fn pdf_parse_permissions(
  document : @pdflite.PdfDocument,
  encrypted : Bool,
  p_mask~ : Int32? = None,
  certified~ : Bool = false,
  signed~ : Bool = false,
) -> PdfPermissions {
  if !encrypted {
    return PdfPermissions::unencrypted(certified~, signed~)
  }
  match p_mask {
    Some(p) => PdfPermissions::from_p_mask(p, certified~, signed~)
    None =>
      match pdf_encrypt_p_mask(document) {
        Some(p) => PdfPermissions::from_p_mask(p, certified~, signed~)
        None => PdfPermissions::restricted(encrypted=true, certified~, signed~)
      }
  }
}

///|
fn PdfSession::can_extract_content(self : PdfSession) -> Bool {
  self.permissions.can_extract || self.permissions.can_copy
}

///|
fn PdfSession::require_extract_permission(
  self : PdfSession,
  action : String,
) -> Unit raise @failure.Failure {
  guard self.can_extract_content() else {
    @failure.reject("permission-denied", "PDF permissions forbid \{action}")
  }
}
