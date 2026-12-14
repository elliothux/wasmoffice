///|
fn WordTree::control_checkbox_text(
  self : WordTree,
  control : ContentControl,
  value : String,
  changes : Array[@xml.SourceChange],
) -> String raise @failure.Failure {
  guard ["true", "false"].contains(value) && control.settings is Some(id) else {
    @failure.reject("invalid-operation", "Invalid checkbox control value")
  }
  let checked = value == "true"
  let mark = if checked { "1" } else { "0" }
  if self.drawing_child(id, "checked", uri=word_2010_uri) is Some(flag) {
    changes.push(
      comment_attribute_change(self, flag, word_2010_uri, "val", mark),
    )
  } else {
    let node = self.nodes[id]
    let markup = "<c:checked xmlns:c=\"\{word_2010_uri}\" c:val=\"\{mark}\"/>"
    changes.push(
      if node.empty {
        {
          node: id,
          offset: node.opening_end - node.start - 2,
          length: 2,
          xml: ">" + markup + "</" + node.qualified + ">",
        }
      } else {
        {
          node: id,
          offset: node.opening_end - node.start,
          length: 0,
          xml: markup,
        }
      },
    )
  }
  let code = self
    .control_checkbox_state(control, checked)
    .bind(id => self.nodes[id].attribute("val", uri=word_2010_uri))
    .unwrap_or(if checked { "2612" } else { "2610" })
  let symbol = @string.parse_int(code[:], radix=16) catch {
    _ => @failure.reject("protected-content", "Invalid checkbox symbol")
  }
  guard symbol.to_char() is Some(symbol) && @xml.valid_text(symbol.to_string()) else {
    @failure.reject("protected-content", "Invalid checkbox symbol")
  }
  symbol.to_string()
}

///|
fn WordTree::control_checkbox_state(
  self : WordTree,
  control : ContentControl,
  checked : Bool,
) -> Int32? {
  guard control.kind == "checkbox" && control.settings is Some(id) else {
    return None
  }
  let state = if checked { "checkedState" } else { "uncheckedState" }
  self.drawing_child(id, state, uri=word_2010_uri)
}

///|
fn WordTree::control_checkbox_font(
  self : WordTree,
  control : ContentControl,
  checked : Bool,
) -> String? {
  self
  .control_checkbox_state(control, checked)
  .bind(id => self.nodes[id].attribute("font", uri=word_2010_uri))
  .filter(font => !font.trim().is_empty())
}

///|
let checkbox_font_slots : ReadOnlyArray[String] = [
  "ascii", "hAnsi", "eastAsia", "cs",
]

///|
fn WordTree::checkbox_font_properties(
  self : WordTree,
  document : @xml.Document,
  font : String,
  existing? : Int32,
) -> String raise @failure.Failure {
  let themes = ["asciiTheme", "hAnsiTheme", "eastAsiaTheme", "cstheme"]
  if existing is Some(id) {
    let old = self.nodes[id]
    guard self.children[id].is_empty() &&
      old.text.trim().is_empty() &&
      old.attributes.all(attribute => {
        attribute.uri == word_uri &&
        (
          attribute.name == "hint" ||
          checkbox_font_slots.contains(attribute.name) ||
          themes.contains(attribute.name)
        )
      }) else {
      @failure.reject("protected-content", "Unknown checkbox font markup")
    }
  }
  let patch : Map[String, String?] = Map([])
  for name in checkbox_font_slots {
    patch[name] = Some(font)
  }
  for name in themes {
    patch[name] = None
  }
  property_markup(self, document, existing, "rFonts", Some(patch))
}

///|
fn WordTree::checkbox_font_change(
  self : WordTree,
  document : @xml.Document,
  run : Int32,
  font : String,
) -> @xml.SourceChange? raise @failure.Failure {
  guard self.child(run, "rPr") is Some(properties) else {
    let fonts = self.checkbox_font_properties(document, font)
    return properties_change(
      self,
      document,
      run,
      "rPr",
      "<od:rPr xmlns:od=\"\{word_uri}\">\{fonts}</od:rPr>",
    )
  }
  let node = self.nodes[properties]
  let existing = self.child(properties, "rFonts")
  let markup = self.checkbox_font_properties(document, font, existing?)
  if existing is None && self.child(properties, "rStyle") is Some(style) {
    return Some({
      node: properties,
      offset: self.nodes[style].end - node.start,
      length: 0,
      xml: markup,
    })
  }
  properties_change(self, document, properties, "rFonts", markup)
}

///|
fn WordTree::control_date_text(
  self : WordTree,
  control : ContentControl,
  value : String,
  changes : Array[@xml.SourceChange],
) -> String raise @failure.Failure {
  guard control.settings is Some(id) &&
    value.length() == 10 &&
    value[4] == '-' &&
    value[7] == '-' &&
    value[:4].iter().all(Char::is_ascii_digit) &&
    value[5:7].iter().all(Char::is_ascii_digit) &&
    value[8:].iter().all(Char::is_ascii_digit) else {
    @failure.reject("invalid-operation", "Content control dates use YYYY-MM-DD")
  }
  let year = @string.parse_int(value[:4]) catch { _ => 0 }
  let month = @string.parse_int(value[5:7]) catch { _ => 0 }
  let day = @string.parse_int(value[8:]) catch { _ => 0 }
  let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
  let days = [
    31,
    if leap {
      29
    } else {
      28
    },
    31,
    30,
    31,
    30,
    31,
    31,
    30,
    31,
    30,
    31,
  ]
  guard year > 0 &&
    month >= 1 &&
    month <= 12 &&
    day >= 1 &&
    day <= days[month - 1] else {
    @failure.reject("invalid-operation", "Invalid Gregorian calendar date")
  }
  let suffix = self.nodes[id]
    .attribute("fullDate", uri=word_uri)
    .filter(value => value.length() > 10 && value[10] == 'T')
    .map(value => value[10:].to_owned())
    .unwrap_or("T00:00:00Z")
  changes.push(
    comment_attribute_change(
      self,
      id,
      word_uri,
      "fullDate",
      property_attribute(value + suffix),
    ),
  )
  let pattern = self.value(id, "dateFormat").unwrap_or("M/d/yyyy")
  let locale = self.value(id, "lid").unwrap_or("en-US").to_lower()
  format_content_control_date(pattern, locale, value, year, month, day, days)
}

///|
fn format_content_control_date(
  pattern : String,
  locale : String,
  date : String,
  year : Int32,
  month : Int32,
  day : Int32,
  days : Array[Int32],
) -> String raise @failure.Failure {
  guard pattern.length() <= 128 else {
    @failure.reject(
      "protected-content", "Content control date format exceeds its limit",
    )
  }
  let months = [
    "January", "February", "March", "April", "May", "June", "July", "August", "September",
    "October", "November", "December",
  ]
  let zh_months = [
    "\u4E00", "\u4E8C", "\u4E09", "\u56DB", "\u4E94", "\u516D", "\u4E03", "\u516B",
    "\u4E5D", "\u5341", "\u5341\u4E00", "\u5341\u4E8C",
  ]
  let weekdays = [
    "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday",
  ]
  let zh_days = [
    "\u4E00", "\u4E8C", "\u4E09", "\u56DB", "\u4E94", "\u516D", "\u65E5",
  ]
  let prior = year - 1
  let weekday = (
      prior +
      prior / 4 -
      prior / 100 +
      prior / 400 +
      days[:month - 1].iter().fold(init=0, (sum, count) => sum + count) +
      day -
      1
    ) %
    7
  let out = StringBuilder()
  let mut quote : Char? = None
  let mut index = 0
  while index < pattern.length() {
    let character = pattern.get_char(index).unwrap_or(' ')
    let units = if character.to_int() > 0xffff { 2 } else { 1 }
    if quote is Some(delimiter) {
      if character == delimiter {
        quote = None
      } else {
        out.write_char(character)
      }
    } else if character == '\'' || character == '"' {
      quote = Some(character)
    } else if ['y', 'M', 'd'].contains(character) {
      let start = index
      while pattern.get_char(index + 1) == Some(character) {
        index += 1
      }
      let token = pattern[start:index + 1]
      let fragment = match token {
        "yyyy" => date[:4].to_owned()
        "yy" => date[2:4].to_owned()
        "MM" => date[5:7].to_owned()
        "M" => month.to_string()
        "dd" => date[8:].to_owned()
        "d" => day.to_string()
        "MMM" if locale.has_prefix("en") => months[month - 1][:3].to_owned()
        "MMMM" if locale.has_prefix("en") => months[month - 1]
        "ddd" if locale.has_prefix("en") => weekdays[weekday][:3].to_owned()
        "dddd" if locale.has_prefix("en") => weekdays[weekday]
        "MMM" | "MMMM" if locale.has_prefix("zh") =>
          zh_months[month - 1] + "\u6708"
        "ddd" if locale.has_prefix("zh") => "\u5468" + zh_days[weekday]
        "dddd" if locale.has_prefix("zh") => "\u661F\u671F" + zh_days[weekday]
        _ =>
          @failure.reject(
            "protected-content", "Unsupported control date format or locale",
          )
      }
      out.write_string(fragment)
    } else {
      out.write_char(character)
    }
    index += units
  }
  guard quote is None else {
    @failure.reject("protected-content", "Unterminated date-format quotation")
  }
  out.to_string()
}
