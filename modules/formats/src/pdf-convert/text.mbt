///|
fn unsigned_decimal(text : String) -> Bool {
  if text.is_empty() || text.trim().to_owned() != text {
    return false
  }
  let pieces = text.split(".").to_array()
  if pieces.length() > 2 ||
    pieces[0].is_empty() ||
    (pieces[0].length() > 1 && pieces[0].has_prefix("0")) {
    return false
  }
  let digits = pieces.join("")
  !digits.is_empty() &&
  digits.length() <= 15 &&
  digits.iter().all(c => c >= '0' && c <= '9') &&
  (pieces.length() == 1 || !pieces[1].is_empty())
}

///|
fn table_number(text : String) -> (String, String)? {
  let clean = text.trim().to_owned().replace_all(old="−", new="-")
  let accounting = clean.has_prefix("(") && clean.has_suffix(")")
  let value = if accounting {
    clean[1:clean.length() - 1].trim().to_owned()
  } else {
    clean
  }
  let negative = value.has_prefix("-")
  let signed = negative || value.has_prefix("+")
  let value = if signed { value[1:].to_owned() } else { value }
  guard !(accounting && signed) else { return None }
  let currency = value
    .get_char(0)
    .filter(ch => "$€£¥".contains(ch.to_string()))
  let percent = value.has_suffix("%")
  guard !(currency is Some(_) && percent) else { return None }
  let value = if currency is Some(_) {
    value[1:].trim().to_owned()
  } else if percent {
    value[:value.length() - 1].trim().to_owned()
  } else {
    value
  }
  let parts = value.split(".").to_array()
  let groups = parts[0].split(",").to_array()
  let grouped = groups.length() > 1
  guard !grouped ||
    (
      groups[0].length() >= 1 &&
      groups[0].length() <= 3 &&
      groups[1:].iter().all(group => group.length() == 3)
    ) else {
    return None
  }
  parts[0] = groups.join("")
  let digits = parts.join(".")
  guard unsigned_decimal(digits) else { return None }
  let sign = if negative || accounting { "-" } else { "" }
  let fraction = if parts.length() == 2 {
    "." + "0".repeat(parts[1].length())
  } else {
    ""
  }
  let integer = if grouped { "#,##0" } else { "0" }
  if percent {
    let normalized = @string.parse_double(digits[:]) catch { _ => return None }
    return Some(
      (sign + (normalized / 100).to_string(), integer + fraction + "%"),
    )
  }
  let pattern = match currency {
    Some(symbol) => "\"\{symbol}\"\{integer}\{fraction}"
    None if grouped || !fraction.is_empty() || accounting => integer + fraction
    _ => "General"
  }
  let pattern = if accounting {
    pattern + ";(" + pattern + ")"
  } else {
    pattern
  }
  Some((sign + digits, pattern))
}
