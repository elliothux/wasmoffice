///|
priv struct NumberCondition {
  operator : String
  threshold : Double
}

///|
fn number_condition(code : String) -> NumberCondition? {
  for operator in ["<=", ">=", "<>", "<", ">", "="] {
    if code.strip_prefix(operator) is Some(number) {
      let threshold = @string.parse_double(number.trim()) catch {
        _ => return None
      }
      guard !threshold.is_nan() && !threshold.is_inf() else { return None }
      return Some({ operator, threshold, })
    }
  }
  None
}

///|
fn NumberCondition::matches(self : NumberCondition, number : Double) -> Bool {
  let threshold = self.threshold
  match self.operator {
    "<=" => number <= threshold
    ">=" => number >= threshold
    "<>" => number != threshold
    "<" => number < threshold
    ">" => number > threshold
    _ => number == threshold
  }
}

///|
fn number_color(code : String) -> String? {
  if code.strip_prefix("color") is Some(index) {
    let index = @string.parse_int(index.trim()) catch { _ => return None }
    guard index >= 1 && index <= 56 else { return None }
    return Some(indexed_style_colors[index + 7])
  }
  match code {
    "black" => Some("000000")
    "blue" => Some("0000ff")
    "cyan" => Some("00ffff")
    "green" => Some("00ff00")
    "magenta" => Some("ff00ff")
    "red" => Some("ff0000")
    "white" => Some("ffffff")
    "yellow" => Some("ffff00")
    _ => None
  }
}

///|
fn number_locale_marker(code : String) -> (String, Int32)? {
  guard code.strip_prefix("$") is Some(body) else { return None }
  guard body.find("-") is Some(separator) else {
    return Some((body.to_owned(), 0))
  }
  let symbol = body[:separator].to_owned()
  let locale = body[separator + 1:].to_owned().to_lower()
  guard !locale.is_empty() else { return None }
  let language = match locale {
    "x-sysdate" => 0xf800
    "x-systime" => 0xf400
    "zh-cn" | "zh-hans" => 0x804
    "zh-tw" | "zh-hant" => 0x404
    "zh-hk" => 0xc04
    "ja" | "ja-jp" => 0x411
    "ko" | "ko-kr" => 0x412
    "en" | "en-us" => 0x409
    "en-gb" => 0x809
    "de" | "de-de" => 0x407
    "es" | "es-es" => 0xc0a
    "fr" | "fr-fr" => 0x40c
    "it" | "it-it" => 0x410
    "nl" | "nl-nl" => 0x413
    "pl" | "pl-pl" => 0x415
    "pt" | "pt-br" => 0x416
    "pt-pt" => 0x816
    "ru" | "ru-ru" => 0x419
    "tr" | "tr-tr" => 0x41f
    "ar" | "ar-sa" => 0x401
    _ => {
      guard locale.length() <= 8 && locale.iter().all(Char::is_ascii_hexdigit) else {
        return Some((symbol, 0))
      }
      let offset = (locale.length() - 4).max(0)
      guard locale[:offset].iter().all(c => c == '0') else { return None }
      let base = locale[offset:]
      @string.parse_int(base, radix=16) catch {
        _ => 0
      }
    }
  }
  Some((symbol, language))
}
