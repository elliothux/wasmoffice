///|
/// Pure validation helpers for spreadsheet cell edits (zero OOXML dependencies).

///|
fn is_valid_xml_scalar(code : Int32) -> Bool {
  code == 0x09 ||
  code == 0x0a ||
  code == 0x0d ||
  (code >= 0x20 && code <= 0xd7ff) ||
  (code >= 0xe000 && code <= 0xfffd) ||
  (code >= 0x10000 && code <= 0x10ffff)
}

///|
fn is_high_surrogate_cu(cu : UInt16) -> Bool {
  cu >= 0xd800 && cu <= 0xdbff
}

///|
fn is_low_surrogate_cu(cu : UInt16) -> Bool {
  cu >= 0xdc00 && cu <= 0xdfff
}

///|
/// Return whether `text` contains only valid XML 1.0 scalars and well-formed UTF-16 pairs.
pub fn is_valid_xml_1_0_text(text : String) -> Bool {
  let len = text.length()
  let mut i = 0
  while i < len {
    let cu = text[i]
    if is_high_surrogate_cu(cu) {
      if i + 1 >= len || !is_low_surrogate_cu(text[i + 1]) {
        return false
      }
      let hi = cu.to_int() - 0xd800
      let lo = text[i + 1].to_int() - 0xdc00
      let scalar = 0x10000 + (hi << 10) + lo
      if !is_valid_xml_scalar(scalar) {
        return false
      }
      i += 2
    } else if is_low_surrogate_cu(cu) {
      return false
    } else {
      if !is_valid_xml_scalar(cu.to_int()) {
        return false
      }
      i += 1
    }
  }
  true
}

///|
/// Return whether `value` is a finite IEEE 754 number admissible in SpreadsheetML `<v>`.
pub fn is_valid_cell_number(value : Double) -> Bool {
  !value.is_nan() && !value.is_inf()
}
